#!/usr/bin/env python3
"""proxygw_gui - interfaz grafica de proxygw (PyQt6).

Es una cara visible del kit CLI: no reimplementa el gateway ni la
autenticacion. Lee y escribe la misma configuracion
(~/.config/proxygw/config) y ejecuta los mismos scripts proxy-on y
proxy-off, de modo que los dos caminos (CLI y GUI) hacen exactamente lo
mismo.

Requiere PyQt6. El lanzador bin/proxygw-gui busca el entorno virtual en
~/.local/share/proxygw/venv (o el que indique PROXYGW_VENV) y, si no lo
encuentra, usa el python3 del sistema.

Uso normal: bin/proxygw-gui
Prueba sin pantalla: QT_QPA_PLATFORM=offscreen bin/proxygw-gui --check
"""

from __future__ import annotations

import os
import shutil
import socket
import sys
from pathlib import Path

from PyQt6.QtCore import QProcess, QTimer, Qt
from PyQt6.QtGui import QFont, QIcon
from PyQt6.QtWidgets import (
    QApplication,
    QDialog,
    QDialogButtonBox,
    QFormLayout,
    QGridLayout,
    QGroupBox,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QMainWindow,
    QMessageBox,
    QPlainTextEdit,
    QPushButton,
    QSpinBox,
    QVBoxLayout,
    QWidget,
)

CFG = Path(
    os.environ.get("PROXYGW_CONFIG") or Path.home() / ".config" / "proxygw" / "config"
)
CFG_DIR = CFG.parent

DEFAULT_NO_PROXY = "localhost,127.0.0.1,::1,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16"
REQUIRED = ("PROXY_HOST", "PROXY_PORT", "PROXY_USER", "PROXY_PASS")

STYLE = """
QGroupBox {
    border: 1px solid palette(mid);
    border-radius: 10px;
    margin-top: 14px;
    padding: 12px 10px 10px 10px;
}
QGroupBox::title {
    subcontrol-origin: margin;
    left: 12px;
    padding: 0 4px;
}
QPushButton {
    padding: 7px 14px;
    border-radius: 8px;
    border: 1px solid palette(mid);
}
QPushButton:disabled { color: palette(mid); }
QPushButton#primario {
    background: #2f7fe0;
    color: white;
    border: none;
    font-weight: bold;
}
QPushButton#primario:disabled { background: #6f8bb0; color: #dfe6ef; }
QLabel#titulo { font-size: 20px; font-weight: bold; }
QLabel#pill {
    border-radius: 11px;
    padding: 3px 12px;
    font-weight: bold;
}
QPlainTextEdit {
    background: palette(base);
    border: 1px solid palette(mid);
    border-radius: 8px;
}
"""


# ---------------------------------------------------------------------------
# Configuracion (mismo formato que el gateway)
# ---------------------------------------------------------------------------
def load_config() -> dict[str, str]:
    cfg: dict[str, str] = {}
    try:
        with open(CFG, encoding="utf-8") as fh:
            for line in fh:
                line = line.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                key, _, value = line.partition("=")
                cfg[key.strip().upper()] = value.strip().strip('"').strip("'")
    except OSError:
        return {}
    if "LISTEN" not in cfg:
        cfg["LISTEN"] = "127.0.0.1:3128"
    if "NO_PROXY" not in cfg:
        cfg["NO_PROXY"] = DEFAULT_NO_PROXY
    return cfg


def save_config(cfg: dict[str, str]) -> None:
    CFG_DIR.mkdir(parents=True, exist_ok=True)
    os.chmod(CFG_DIR, 0o700)
    order = ("PROXY_HOST", "PROXY_PORT", "PROXY_USER", "PROXY_PASS", "LISTEN", "NO_PROXY")
    lines = ["# proxygw - datos del proxy externo (NO compartir este archivo)"]
    for key in order:
        if cfg.get(key):
            lines.append(f"{key}={cfg[key]}")
    fd = os.open(CFG, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines) + "\n")
    os.chmod(CFG, 0o600)


def local_port(cfg: dict[str, str]) -> int:
    try:
        return int(cfg.get("LISTEN", "127.0.0.1:3128").rpartition(":")[2])
    except ValueError:
        return 3128


def port_open(port: int) -> bool:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.settimeout(0.25)
        return sock.connect_ex(("127.0.0.1", port)) == 0


def find_tool(name: str) -> str | None:
    found = shutil.which(name)
    if found:
        return found
    beside = Path(__file__).resolve().parent / name
    if beside.is_file() and os.access(beside, os.X_OK):
        return str(beside)
    return None


# ---------------------------------------------------------------------------
# Dialogo de ajustes
# ---------------------------------------------------------------------------
class SettingsDialog(QDialog):
    def __init__(self, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.setWindowTitle("proxygw - ajustes")
        self.setMinimumWidth(460)

        cfg = load_config()
        self.host = QLineEdit(cfg.get("PROXY_HOST", ""))
        self.host.setPlaceholderText("proxy.empresa.com")
        self.port = QSpinBox()
        self.port.setRange(1, 65535)
        self.port.setValue(_safe_int(cfg.get("PROXY_PORT"), 8080))
        self.user = QLineEdit(cfg.get("PROXY_USER", ""))
        self.password = QLineEdit(cfg.get("PROXY_PASS", ""))
        self.password.setEchoMode(QLineEdit.EchoMode.Password)
        self.listen = QSpinBox()
        self.listen.setRange(1, 65535)
        self.listen.setValue(local_port(cfg))
        self.no_proxy = QLineEdit(cfg.get("NO_PROXY", DEFAULT_NO_PROXY))

        show = QPushButton("Ver")
        show.setCheckable(True)
        show.setFixedWidth(56)
        show.toggled.connect(
            lambda on: self.password.setEchoMode(
                QLineEdit.EchoMode.Normal if on else QLineEdit.EchoMode.Password
            )
        )
        pass_row = QHBoxLayout()
        pass_row.setContentsMargins(0, 0, 0, 0)
        pass_row.addWidget(self.password)
        pass_row.addWidget(show)

        form = QFormLayout()
        form.addRow("Host del proxy", self.host)
        form.addRow("Puerto del proxy", self.port)
        form.addRow("Usuario", self.user)
        form.addRow("Contrasena", pass_row)
        form.addRow("Puerto local", self.listen)
        form.addRow("Excluir (no_proxy)", self.no_proxy)

        note = QLabel(
            "Se guarda en <code>~/.config/proxygw/config</code> con permisos 600.\n"
            "Despues de guardar, pulsa <b>Activar</b> para aplicar los cambios."
        )
        note.setWordWrap(True)
        note.setTextFormat(Qt.TextFormat.RichText)
        note.setStyleSheet("color: palette(mid);")

        buttons = QDialogButtonBox(
            QDialogButtonBox.StandardButton.Save | QDialogButtonBox.StandardButton.Cancel
        )
        buttons.button(QDialogButtonBox.StandardButton.Save).setText("Guardar")
        buttons.button(QDialogButtonBox.StandardButton.Cancel).setText("Cancelar")
        buttons.accepted.connect(self._save)
        buttons.rejected.connect(self.reject)

        layout = QVBoxLayout(self)
        layout.setSpacing(12)
        layout.addLayout(form)
        layout.addWidget(note)
        layout.addWidget(buttons)

    def values(self) -> dict[str, str]:
        return {
            "PROXY_HOST": self.host.text().strip(),
            "PROXY_PORT": str(self.port.value()),
            "PROXY_USER": self.user.text().strip(),
            "PROXY_PASS": self.password.text(),
            "LISTEN": f"127.0.0.1:{self.listen.value()}",
            "NO_PROXY": self.no_proxy.text().strip() or DEFAULT_NO_PROXY,
        }

    def _save(self) -> None:
        values = self.values()
        if any(not values[key] for key in REQUIRED):
            QMessageBox.warning(
                self,
                "Datos incompletos",
                "Host, puerto, usuario y contrasena son obligatorios.",
            )
            return
        try:
            save_config(values)
        except OSError as exc:
            QMessageBox.critical(self, "No se pudo guardar", str(exc))
            return
        self.accept()


def _safe_int(value: str | None, default: int) -> int:
    try:
        return int(value or default)
    except ValueError:
        return default


# ---------------------------------------------------------------------------
# Ventana principal
# ---------------------------------------------------------------------------
class MainWindow(QMainWindow):
    def __init__(self) -> None:
        super().__init__()
        self.setWindowTitle("proxygw - proxy con autenticacion Digest")
        self.resize(760, 620)
        self.setWindowIcon(QIcon.fromTheme("proxygw", QIcon.fromTheme("network-proxy")))

        self._busy = False
        self._probes: set[QProcess] = set()
        self._value_labels: dict[str, QLabel] = {}

        central = QWidget()
        self.setCentralWidget(central)
        root = QVBoxLayout(central)
        root.setContentsMargins(18, 16, 18, 16)
        root.setSpacing(14)

        # --- cabecera ---------------------------------------------------
        header = QHBoxLayout()
        title_box = QVBoxLayout()
        title_box.setSpacing(2)
        title = QLabel("proxygw")
        title.setObjectName("titulo")
        subtitle = QLabel(
            "Gateway local con autenticacion Digest para el proxy de la red"
        )
        subtitle.setStyleSheet("color: palette(mid);")
        title_box.addWidget(title)
        title_box.addWidget(subtitle)
        header.addLayout(title_box)
        header.addStretch(1)
        self.pill = QLabel("Comprobando...")
        self.pill.setObjectName("pill")
        header.addWidget(self.pill, alignment=Qt.AlignmentFlag.AlignVCenter)

        # --- estado -----------------------------------------------------
        status_box = QGroupBox("Estado")
        grid = QGridLayout(status_box)
        grid.setColumnStretch(1, 1)
        rows = (
            ("servicio", "Servicio systemd"),
            ("puerto", "Puerto local"),
            ("escritorio", "Proxy del escritorio"),
            ("externo", "Proxy externo"),
            ("apt", "Integracion con apt"),
        )
        for index, (key, text) in enumerate(rows):
            label = QLabel(text + ":")
            label.setStyleSheet("color: palette(mid);")
            value = QLabel("-")
            value.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
            value.setWordWrap(True)
            grid.addWidget(label, index, 0, Qt.AlignmentFlag.AlignTop)
            grid.addWidget(value, index, 1)
            self._value_labels[key] = value

        # --- acciones ---------------------------------------------------
        actions_box = QGroupBox("Acciones")
        actions = QVBoxLayout(actions_box)
        self.btn_on = QPushButton("Activar proxy")
        self.btn_on.setObjectName("primario")
        self.btn_on.clicked.connect(self.activate)
        self.btn_off = QPushButton("Desactivar proxy del sistema")
        self.btn_off.clicked.connect(lambda: self.run_tool("proxy-off", []))
        self.btn_stop = QPushButton("Parar gateway")
        self.btn_stop.setToolTip(
            "Desactiva el proxy y para el gateway. apt ya no podra actualizar "
            "en esta red hasta que lo vuelvas a activar."
        )
        self.btn_stop.clicked.connect(self.stop_gateway)
        self.btn_settings = QPushButton("Ajustes...")
        self.btn_settings.clicked.connect(self.open_settings)
        for button in (self.btn_on, self.btn_off, self.btn_stop, self.btn_settings):
            actions.addWidget(button)
        actions.addStretch(1)
        self.btn_refresh = QPushButton("Actualizar estado")
        self.btn_refresh.clicked.connect(self.refresh)
        actions.addWidget(self.btn_refresh)

        columns = QHBoxLayout()
        columns.setSpacing(14)
        columns.addWidget(status_box, 3)
        columns.addWidget(actions_box, 2)

        # --- registro ---------------------------------------------------
        log_box = QGroupBox("Registro")
        log_layout = QVBoxLayout(log_box)
        self.log = QPlainTextEdit()
        self.log.setReadOnly(True)
        self.log.setFont(QFont("monospace", 9))
        self.log.setMaximumBlockCount(4000)
        log_layout.addWidget(self.log)
        log_buttons = QHBoxLayout()
        self.btn_journal = QPushButton("Ver log del gateway")
        self.btn_journal.clicked.connect(self.show_gateway_log)
        self.btn_clear = QPushButton("Limpiar")
        self.btn_clear.clicked.connect(self.log.clear)
        log_buttons.addWidget(self.btn_journal)
        log_buttons.addWidget(self.btn_clear)
        log_buttons.addStretch(1)
        log_layout.addLayout(log_buttons)

        root.addLayout(header)
        root.addLayout(columns)
        root.addWidget(log_box, 1)

        self.statusBar().showMessage(f"Configuracion: {CFG}")
        self._timer = QTimer(self)
        self._timer.timeout.connect(self.refresh)
        self._timer.start(4000)
        self.refresh()

    # -- utilidades -----------------------------------------------------
    def append(self, text: str) -> None:
        text = text.rstrip("\n")
        if text:
            self.log.appendPlainText(text)

    def set_busy(self, busy: bool) -> None:
        self._busy = busy
        for button in (
            self.btn_on,
            self.btn_off,
            self.btn_stop,
            self.btn_settings,
            self.btn_refresh,
        ):
            button.setEnabled(not busy)
        if busy:
            QApplication.setOverrideCursor(Qt.CursorShape.BusyCursor)
        else:
            QApplication.restoreOverrideCursor()

    def probe(self, program: str, args: list[str], callback) -> None:
        """Ejecuta un comando corto y entrega su salida a callback."""
        process = QProcess(self)
        self._probes.add(process)
        process.setProcessChannelMode(QProcess.ProcessChannelMode.MergedChannels)
        answered = False

        def done() -> None:
            nonlocal answered
            if answered:  # errorOccurred y finished pueden llegar los dos
                return
            answered = True
            text = bytes(process.readAllStandardOutput()).decode("utf-8", "replace")
            self._probes.discard(process)
            process.deleteLater()
            callback(text)

        process.finished.connect(lambda *_: done())
        process.errorOccurred.connect(lambda *_: done())
        process.start(program, args)

    # -- acciones -------------------------------------------------------
    def run_tool(self, tool: str, args: list[str]) -> None:
        if self._busy:
            return
        path = find_tool(tool)
        if not path:
            QMessageBox.critical(
                self,
                "Falta " + tool,
                f"No encuentro '{tool}' ni en el PATH ni junto a esta ventana.\n\n"
                "Instala el kit con:\n    ./proxygw-setup.sh instalar",
            )
            return

        self.append("")
        self.append(f"$ {tool} {' '.join(args)}".rstrip())
        self.set_busy(True)

        process = QProcess(self)
        process.setProcessChannelMode(QProcess.ProcessChannelMode.MergedChannels)
        # Sin entrada interactiva: si el script pidiera algo, recibe EOF en
        # vez de dejar la ventana bloqueada esperando una respuesta.
        process.setStandardInputFile(os.devnull)
        process.readyReadStandardOutput.connect(
            lambda: self.append(
                bytes(process.readAllStandardOutput()).decode("utf-8", "replace")
            )
        )

        done = False

        def finished(code: int, _status) -> None:
            nonlocal done
            if done:
                return
            done = True
            self.set_busy(False)
            if code == 0:
                self.append(f"({tool} termino correctamente)")
            else:
                self.append(f"({tool} termino con codigo {code})")
            process.deleteLater()
            self.refresh()

        def failed(error) -> None:
            nonlocal done
            if done or error != QProcess.ProcessError.FailedToStart:
                return
            done = True
            self.set_busy(False)
            self.append(f"(no se pudo ejecutar {tool}: {process.errorString()})")
            process.deleteLater()
            self.refresh()

        process.finished.connect(finished)
        process.errorOccurred.connect(failed)
        process.start(path, args)

    def activate(self) -> None:
        cfg = load_config()
        if any(not cfg.get(key) for key in REQUIRED):
            self.append("Faltan datos del proxy: abriendo ajustes.")
            if not self.open_settings():
                self.append("Activacion cancelada: no hay configuracion.")
                return
        self.run_tool("proxy-on", [])

    def stop_gateway(self) -> None:
        answer = QMessageBox.question(
            self,
            "Parar el gateway",
            "Se desactivara el proxy del sistema y se parara el gateway.\n\n"
            "apt ya no podra actualizar en esta red hasta que lo actives de nuevo.",
            QMessageBox.StandardButton.Yes | QMessageBox.StandardButton.No,
            QMessageBox.StandardButton.No,
        )
        if answer == QMessageBox.StandardButton.Yes:
            self.run_tool("proxy-off", ["--todo"])

    def open_settings(self) -> bool:
        dialog = SettingsDialog(self)
        if dialog.exec() != QDialog.DialogCode.Accepted:
            return False
        values = dialog.values()
        self.append(f"Configuracion guardada en {CFG}")
        self.append(
            f"  proxy externo: {values['PROXY_HOST']}:{values['PROXY_PORT']} "
            f"(usuario {values['PROXY_USER']})"
        )
        self.append(f"  gateway local: {values['LISTEN']}")
        cfg = load_config()
        if port_open(local_port(cfg)):
            self.append("  El gateway sigue con la configuracion anterior: pulsa Activar.")
        self.refresh()
        return True

    def show_gateway_log(self) -> None:
        journalctl = shutil.which("journalctl")
        fallback = CFG_DIR / "proxygw.log"
        if journalctl:
            self.append("")
            self.append("$ journalctl --user -u proxygw.service -n 40")
            self.probe(
                journalctl,
                ["--user", "-u", "proxygw.service", "-n", "40", "--no-pager"],
                lambda text: self.append(text or "(sin entradas)"),
            )
        elif fallback.exists():
            try:
                self.append("")
                self.append(f"$ tail -n 40 {fallback}")
                self.append("\n".join(fallback.read_text(encoding="utf-8").splitlines()[-40:]))
            except OSError as exc:
                self.append(f"No se pudo leer {fallback}: {exc}")
        else:
            self.append("No hay journalctl ni log en segundo plano que mostrar.")

    # -- estado ---------------------------------------------------------
    def refresh(self) -> None:
        cfg = load_config()
        port = local_port(cfg)
        listening = port_open(port)
        configured = all(cfg.get(key) for key in REQUIRED)

        self._value_labels["puerto"].setText(
            f"127.0.0.1:{port} - {'a la escucha' if listening else 'cerrado'}"
        )
        self._value_labels["externo"].setText(
            f"{cfg['PROXY_HOST']}:{cfg['PROXY_PORT']} (usuario {cfg['PROXY_USER']})"
            if configured
            else "sin configurar (abre Ajustes)"
        )
        apt_script = Path("/usr/local/bin/apt-proxy-auto")
        apt_conf = Path("/etc/apt/apt.conf.d/95proxy-auto.conf")
        if apt_script.exists() and apt_conf.exists():
            self._value_labels["apt"].setText(
                "instalada (apt usa el gateway si esta escuchando)"
            )
        else:
            self._value_labels["apt"].setText(
                "no instalada - ./proxygw-setup.sh instalar"
            )

        systemctl = shutil.which("systemctl")
        if systemctl:
            self.probe(
                systemctl,
                ["--user", "is-active", "proxygw.service"],
                lambda text: self._apply_status(
                    text.strip() or "inactivo", listening, configured
                ),
            )
        else:
            self._value_labels["servicio"].setText("sin systemd de usuario")
            self._apply_pill(listening, configured)

        gsettings = shutil.which("gsettings")
        if gsettings:
            self.probe(
                gsettings,
                ["get", "org.gnome.system.proxy", "mode"],
                lambda text: self._value_labels["escritorio"].setText(
                    {"manual": "manual (apunta al gateway)", "none": "desactivado"}.get(
                        text.strip().strip("'"), text.strip() or "-"
                    )
                ),
            )
        else:
            self._value_labels["escritorio"].setText("sin GNOME/gsettings")

    def _apply_status(self, state: str, listening: bool, configured: bool) -> None:
        text = {
            "active": "activo",
            "inactive": "parado",
            "failed": "en fallo",
            "activating": "arrancando",
            "deactivating": "parando",
        }.get(state, state)
        self._value_labels["servicio"].setText(text)
        self._apply_pill(listening, configured)

    def _apply_pill(self, listening: bool, configured: bool) -> None:
        if listening:
            label, background, color = "PROXY ACTIVO", "#1f7a3d", "white"
        elif configured:
            label, background, color = "GATEWAY PARADO", "#8a5a00", "white"
        else:
            label, background, color = "SIN CONFIGURAR", "#5a6675", "white"
        self.pill.setText(label)
        self.pill.setStyleSheet(
            f"background: {background}; color: {color}; border-radius: 11px;"
            " padding: 3px 12px; font-weight: bold;"
        )


def main(argv: list[str]) -> int:
    app = QApplication(argv)
    app.setApplicationName("proxygw")
    app.setApplicationDisplayName("proxygw")
    app.setDesktopFileName("proxygw-gui")
    app.setStyleSheet(STYLE)

    window = MainWindow()
    if "--check" in argv:
        window.show()
        app.processEvents()
        window.close()
        return 0
    window.show()
    return app.exec()


if __name__ == "__main__":
    sys.exit(main(sys.argv))
