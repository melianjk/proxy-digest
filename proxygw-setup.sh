#!/usr/bin/env bash
# proxygw-setup.sh: instala o desinstala proxygw y su integracion con apt.
#
# Uso:
#   ./proxygw-setup.sh instalar     [--sin-apt] [--simular] [--con-venv]
#   ./proxygw-setup.sh desinstalar  [--sin-apt] [--simular] [--si]
#                                   [--borrar-credenciales]
#   ./proxygw-setup.sh estado
#
# "instalar" copia los archivos de esta carpeta a ~/.local/bin y
# ~/.config/systemd/user, y con sudo a /usr/local/bin y /etc/apt/apt.conf.d.
# Tambien crea lanzadores de usuario para los navegadores Chromium que
# encuentre instalados, para que respeten el proxy del sistema tambien en
# escritorios que no son GNOME (por ejemplo XFCE).
# No arranca el gateway: despues hay que ejecutar "proxy-on", que pide las
# credenciales la primera vez.
#
# "desinstalar" hace lo mismo que la seccion 7 del manual. Pide confirmacion
# antes de borrar; "--si" no pregunta y, en ese caso, la contrasena se
# conserva salvo que se indique "--borrar-credenciales".
#
# "--con-venv" crea ~/.local/share/proxygw/venv e instala PyQt6 ahi (solo
# para la interfaz grafica; el gateway y los scripts no necesitan nada de
# esto). Sin esa opcion, si falta PyQt6 se avisa y se explica como ponerlo.
#
# "--simular" solo muestra lo que haria, sin tocar nada.
#
# No ejecutar con sudo: el script pide sudo solo para los dos archivos de
# apt, que son los unicos fuera del directorio personal.

set -uo pipefail

DIR=$(cd -- "$(dirname -- "$0")" && pwd -P)
ACCION=${1:-}
shift 2>/dev/null || true

SIMULAR=0
SIN_APT=0
SI=0
BORRAR_CRED=0
CON_VENV=0
HAY_GUI=0
for arg in "$@"; do
    case "$arg" in
        --simular)             SIMULAR=1 ;;
        --sin-apt)             SIN_APT=1 ;;
        --si)                  SI=1 ;;
        --borrar-credenciales) BORRAR_CRED=1 ;;
        --con-venv)            CON_VENV=1 ;;
        *) echo "Opcion desconocida: $arg" >&2; exit 2 ;;
    esac
done

APT_SCRIPT=/usr/local/bin/apt-proxy-auto
APT_CONF=/etc/apt/apt.conf.d/95proxy-auto.conf
APT_VIEJO=/etc/apt/apt.conf.d/95proxy-auto
LOG=/tmp/apt-proxy-auto.log
CFG_DIR="$HOME/.config/proxygw"
GUI_APP="$HOME/.local/bin/proxygw-gui"
GUI_PY="$HOME/.local/bin/proxygw_gui.py"
DESKTOP_FILE="$HOME/.local/share/applications/proxygw-gui.desktop"
ICON_FILE="$HOME/.local/share/icons/hicolor/scalable/apps/proxygw.svg"
GUI_VENV="$HOME/.local/share/proxygw/venv"
APPS_SISTEMA=/usr/share/applications
APPS_SNAP=/var/lib/snapd/desktop/applications
APPS_USUARIO="$HOME/.local/share/applications"
NAVEGADORES="google-chrome.desktop com.google.Chrome.desktop chromium.desktop brave-browser.desktop microsoft-edge.desktop vivaldi-stable.desktop"
MARCA_NAVEGADOR="X-Proxygw-Override=true"

paso() { printf '\n== %s ==\n' "$*"; }
dato() { printf '  %s\n' "$*"; }
aviso() { printf '  AVISO: %s\n' "$*" >&2; }

run() {
    if [ "$SIMULAR" -eq 1 ]; then
        printf '  [simulado] %s\n' "$*"
    else
        "$@"
    fi
}

run_root() {
    if [ "$SIMULAR" -eq 1 ]; then
        printf '  [simulado] sudo %s\n' "$*"
    elif [ "$(id -u)" -eq 0 ]; then
        "$@"
    else
        sudo "$@"
    fi
}

confirmar() {
    [ "$SI" -eq 1 ] && return 0
    if [ ! -t 0 ]; then
        aviso "sin terminal interactiva; usa --si para confirmar"
        return 1
    fi
    local r
    read -r -p "  $1 [s/N] " r
    case "$r" in
        [sS]|[sS][iI]) return 0 ;;
        *) return 1 ;;
    esac
}

comprobar_kit() {
    local faltan=0 f
    for f in bin/proxygw bin/proxy-on bin/proxy-off systemd/proxygw.service; do
        [ -f "$DIR/$f" ] || { aviso "falta $DIR/$f"; faltan=1; }
    done
    if [ "$SIN_APT" -eq 0 ]; then
        for f in apt/apt-proxy-auto apt/95proxy-auto.conf; do
            [ -f "$DIR/$f" ] || { aviso "falta $DIR/$f"; faltan=1; }
        done
    fi
    # La GUI es opcional: si faltan sus archivos se avisa y se sigue sin ella.
    HAY_GUI=1
    for f in bin/proxygw-gui bin/proxygw_gui.py desktop/proxygw-gui.desktop \
             assets/proxygw.svg; do
        if [ ! -f "$DIR/$f" ]; then
            aviso "falta $DIR/$f: se instalara el kit sin interfaz grafica"
            HAY_GUI=0
        fi
    done
    return "$faltan"
}

pyqt_disponible() {
    if [ -x "$GUI_VENV/bin/python" ] &&
        "$GUI_VENV/bin/python" -c 'import PyQt6' >/dev/null 2>&1; then
        echo "entorno virtual ($GUI_VENV)"
        return 0
    fi
    if python3 -c 'import PyQt6' >/dev/null 2>&1; then
        echo "python3 del sistema"
        return 0
    fi
    return 1
}

instalar_gui() {
    paso "2/5 Interfaz grafica"
    if [ "$HAY_GUI" -eq 0 ]; then
        dato "omitida: faltan archivos de la GUI en el kit"
        return 0
    fi

    run install -d "$HOME/.local/bin" \
        "$HOME/.local/share/applications" \
        "$HOME/.local/share/icons/hicolor/scalable/apps"
    run install -m 755 "$DIR/bin/proxygw-gui" "$GUI_APP"
    run install -m 644 "$DIR/bin/proxygw_gui.py" "$GUI_PY"
    run install -m 644 "$DIR/desktop/proxygw-gui.desktop" "$DESKTOP_FILE"
    run install -m 644 "$DIR/assets/proxygw.svg" "$ICON_FILE"
    dato "lanzador: proxygw-gui (y entrada en el menu de aplicaciones)"

    if [ "$CON_VENV" -eq 1 ]; then
        paso "2/5b Entorno virtual con PyQt6"
        if [ "$SIMULAR" -eq 1 ]; then
            printf '  [simulado] python3 -m venv %s\n' "$GUI_VENV"
            printf '  [simulado] %s/bin/python -m pip install PyQt6\n' "$GUI_VENV"
        elif ! python3 -m venv "$GUI_VENV"; then
            aviso "no se pudo crear el entorno virtual; la GUI no arrancara"
            aviso "prueba: sudo apt install python3-venv python3-pyqt6"
        else
            dato "entorno virtual en $GUI_VENV"
            if "$GUI_VENV/bin/python" -m pip install --quiet PyQt6; then
                dato "PyQt6 instalado"
            else
                aviso "pip no pudo instalar PyQt6 (sin red?) - la GUI no arrancara"
            fi
        fi
    elif [ "$SIMULAR" -eq 0 ]; then
        if pyqt_disponible >/dev/null; then
            dato "PyQt6: $(pyqt_disponible)"
        else
            aviso "falta PyQt6 y no hay entorno virtual"
            dato "para la GUI:  sudo apt install python3-pyqt6"
            dato "o bien:       ./proxygw-setup.sh instalar --con-venv"
        fi
    fi
}

origen_desktop() {
    local id=$1 d
    for d in "$APPS_SISTEMA" "$APPS_SNAP"; do
        if [ -f "$d/$id" ]; then
            printf '%s\n' "$d/$id"
            return 0
        fi
    done
    return 1
}

instalar_navegadores() {
    paso "3/5 Lanzadores de navegadores (Chrome/Chromium)"
    local id origen destino copiados=0 omitidos=0 vistos=0
    run install -d "$APPS_USUARIO"
    for id in $NAVEGADORES; do
        origen=$(origen_desktop "$id") || continue
        vistos=$((vistos + 1))
        destino="$APPS_USUARIO/$id"
        if [ -e "$destino" ] && ! grep -qF "$MARCA_NAVEGADOR" "$destino" 2>/dev/null; then
            aviso "$id ya existe y no es de proxygw; se deja como esta"
            omitidos=$((omitidos + 1))
            continue
        fi
        if [ "$SIMULAR" -eq 1 ]; then
            printf '  [simulado] %s -> %s con XDG_CURRENT_DESKTOP=GNOME\n' \
                "$origen" "$destino"
            copiados=$((copiados + 1))
            continue
        fi
        if ! cp "$origen" "$destino"; then
            aviso "no se pudo copiar $origen"
            omitidos=$((omitidos + 1))
            continue
        fi
        sed -i 's|^Exec=|Exec=env XDG_CURRENT_DESKTOP=GNOME |' "$destino"
        sed -i "/^\[Desktop Entry\]/a $MARCA_NAVEGADOR" "$destino"
        if command -v desktop-file-validate >/dev/null 2>&1 &&
            ! desktop-file-validate "$destino" >/dev/null 2>&1; then
            aviso "$id no pasa desktop-file-validate; se descarta"
            rm -f "$destino"
            omitidos=$((omitidos + 1))
            continue
        fi
        dato "override: $destino"
        copiados=$((copiados + 1))
    done
    if [ "$vistos" -eq 0 ]; then
        dato "no hay navegadores Chromium instalados; nada que hacer"
    else
        dato "navegadores con override: $copiados (omitidos: $omitidos)"
    fi
    # Quitar overrides nuestros cuyo navegador ya no esta instalado.
    for id in $NAVEGADORES; do
        destino="$APPS_USUARIO/$id"
        [ -e "$destino" ] || continue
        origen_desktop "$id" >/dev/null 2>&1 && continue
        if grep -qF "$MARCA_NAVEGADOR" "$destino" 2>/dev/null; then
            run rm -f "$destino"
            dato "quitado (navegador ya no instalado): $destino"
        fi
    done
}

borrar_overrides_navegadores() {
    paso "5/8 Lanzadores de navegadores"
    local id destino borrados=0
    for id in $NAVEGADORES; do
        destino="$APPS_USUARIO/$id"
        [ -e "$destino" ] || continue
        if grep -qF "$MARCA_NAVEGADOR" "$destino" 2>/dev/null; then
            run rm -f "$destino"
            dato "quitado: $destino"
            borrados=$((borrados + 1))
        else
            dato "se conserva (no es de proxygw): $destino"
        fi
    done
    [ "$borrados" -ne 0 ] || dato "no habia overrides de navegadores"
}

estado_navegadores() {
    paso "Navegadores (Chromium)"
    local id destino hay=0
    for id in $NAVEGADORES; do
        origen_desktop "$id" >/dev/null 2>&1 || continue
        hay=1
        destino="$APPS_USUARIO/$id"
        if [ -e "$destino" ] && grep -qF "$MARCA_NAVEGADOR" "$destino" 2>/dev/null; then
            dato "si  $id (override proxygw)"
        else
            dato "no  $id (override ausente; ejecuta instalar)"
        fi
    done
    [ "$hay" -eq 1 ] || dato "no hay navegadores Chromium instalados"
}

estado() {
    paso "Gateway"
    if systemctl --user is-active --quiet proxygw.service 2>/dev/null; then
        dato "servicio systemd: activo"
    else
        dato "servicio systemd: parado o no instalado"
    fi
    if ss -ltn 2>/dev/null | grep -q '127.0.0.1:3128'; then
        dato "puerto 127.0.0.1:3128: a la escucha"
    else
        dato "puerto 127.0.0.1:3128: cerrado"
    fi
    if command -v gsettings >/dev/null 2>&1; then
        dato "GNOME proxy mode: $(gsettings get org.gnome.system.proxy mode 2>/dev/null)"
        local mode
        mode=$(gsettings get org.gnome.system.proxy mode 2>/dev/null | tr -d "'")
        if [ "$mode" = "none" ] &&
            ss -ltn 2>/dev/null | grep -q '127.0.0.1:3128'; then
            dato "modo: proxy del sistema apagado; gateway vivo para apt"
        fi
    fi
    local hook
    hook=$(grep -c 'proxygw' "$HOME/.bashrc" 2>/dev/null)
    [ -n "$hook" ] || hook=0
    dato "hook en ~/.bashrc: $hook lineas"

    paso "Archivos"
    local f
    for f in "$HOME/.local/bin/proxygw" "$HOME/.local/bin/proxy-on" \
             "$HOME/.local/bin/proxy-off" \
             "$HOME/.config/systemd/user/proxygw.service"; do
        if [ -e "$f" ]; then dato "si  $f"; else dato "no  $f"; fi
    done
    if [ -e "$APT_SCRIPT" ]; then dato "si  $APT_SCRIPT"; else dato "no  $APT_SCRIPT"; fi
    if [ -e "$APT_CONF" ]; then dato "si  $APT_CONF"; else dato "no  $APT_CONF"; fi
    if apt-config dump 2>/dev/null | grep -q 'Proxy-Auto-Detect'; then
        dato "config de apt: Proxy-Auto-Detect presente"
    else
        dato "config de apt: Proxy-Auto-Detect ausente"
    fi
    if [ -e "$CFG_DIR/config" ]; then
        dato "credenciales: $CFG_DIR/config (existe)"
    else
        dato "credenciales: no configuradas todavia"
    fi

    paso "Interfaz grafica"
    if [ -e "$GUI_APP" ]; then dato "si  $GUI_APP"; else dato "no  $GUI_APP"; fi
    if [ -e "$DESKTOP_FILE" ]; then
        dato "si  $DESKTOP_FILE"
    else
        dato "no  $DESKTOP_FILE"
    fi
    if pyqt_disponible >/dev/null; then
        dato "PyQt6: $(pyqt_disponible)"
    else
        dato "PyQt6: no instalado (la GUI no arrancara; usa proxy-on)"
    fi

    estado_navegadores

    if [ -r "$LOG" ]; then
        paso "Ultimas decisiones de apt"
        tail -3 "$LOG" 2>/dev/null | sed 's/^/  /'
    fi
}

instalar() {
    comprobar_kit || return 1

    if [ "$SIMULAR" -eq 1 ]; then
        paso "Simulacion de la instalacion"
    else
        paso "Instalacion"
    fi

    if ! command -v python3 >/dev/null 2>&1; then
        aviso "falta python3; el gateway no podra arrancar"
        return 1
    fi
    dato "python3: $(command -v python3)"

    paso "1/5 Scripts del usuario"
    run install -d "$HOME/.local/bin" "$HOME/.config/systemd/user"
    run install -m 755 "$DIR/bin/proxygw"  "$HOME/.local/bin/proxygw"
    run install -m 755 "$DIR/bin/proxy-on" "$HOME/.local/bin/proxy-on"
    run install -m 755 "$DIR/bin/proxy-off" "$HOME/.local/bin/proxy-off"
    run install -m 644 "$DIR/systemd/proxygw.service" \
        "$HOME/.config/systemd/user/proxygw.service"
    run systemctl --user daemon-reload

    instalar_gui
    instalar_navegadores

    paso "4/5 Integracion con apt (pide sudo)"
    if [ "$SIN_APT" -eq 1 ]; then
        dato "omitida por --sin-apt"
    else
        run_root install -m 755 -o root -g root "$DIR/apt/apt-proxy-auto" "$APT_SCRIPT"
        run_root install -m 644 -o root -g root "$DIR/apt/95proxy-auto.conf" "$APT_CONF"
        if [ -e "$APT_VIEJO" ]; then
            run_root rm -f "$APT_VIEJO"
        fi
    fi

    paso "5/5 Comprobacion"
    if [ "$SIMULAR" -eq 1 ]; then
        dato "simulacion terminada; no se comprueba nada"
        return 0
    fi
    local problemas=0 id destino
    for f in "$HOME/.local/bin/proxygw" "$HOME/.local/bin/proxy-on" \
             "$HOME/.local/bin/proxy-off" \
             "$HOME/.config/systemd/user/proxygw.service"; do
        if [ -x "$f" ] || [ -e "$f" ]; then
            dato "ok  $f"
        else
            aviso "no quedo $f"; problemas=1
        fi
    done
    if [ "$HAY_GUI" -eq 1 ]; then
        for f in "$GUI_APP" "$GUI_PY" "$DESKTOP_FILE" "$ICON_FILE"; do
            if [ -e "$f" ]; then dato "ok  $f"; else aviso "no quedo $f"; problemas=1; fi
        done
        if pyqt_disponible >/dev/null; then
            dato "ok  PyQt6: $(pyqt_disponible)"
        else
            aviso "la GUI no arrancara: falta PyQt6"
        fi
    fi
    for id in $NAVEGADORES; do
        origen_desktop "$id" >/dev/null 2>&1 || continue
        destino="$APPS_USUARIO/$id"
        if [ -e "$destino" ] && grep -qF "$MARCA_NAVEGADOR" "$destino" 2>/dev/null; then
            dato "ok  $destino"
        else
            aviso "no quedo el override de $id"; problemas=1
        fi
    done
    if [ "$SIN_APT" -eq 0 ]; then
        if [ -e "$APT_SCRIPT" ] && [ -e "$APT_CONF" ]; then
            dato "ok  $APT_SCRIPT"
            dato "ok  $APT_CONF"
        else
            aviso "la integracion con apt no quedo instalada"; problemas=1
        fi
        if apt-config dump 2>/dev/null | grep -q 'Proxy-Auto-Detect'; then
            dato "ok  apt lee Proxy-Auto-Detect"
        else
            aviso "apt no ve Proxy-Auto-Detect"; problemas=1
        fi
    fi

    if [ "$problemas" -ne 0 ]; then
        return 1
    fi
    paso "Siguiente paso"
    dato "proxy-on    (arranca el gateway; la primera vez pide credenciales)"
    if [ "$HAY_GUI" -eq 1 ]; then
        dato "proxygw-gui (interfaz grafica; tambien esta en el menu de"
        dato "             aplicaciones, seccion Red)"
    fi
    if systemctl --user is-active --quiet proxygw.service 2>/dev/null; then
        dato "proxy-on (reinicia el gateway) para usar la version recien"
        dato "instalada"
    fi
    return 0
}

desinstalar() {
    paso "Aviso"
    dato "Se quitaran: scripts, unidad systemd, hook de ~/.bashrc, entorno,"
    dato "lanzadores de navegadores, integracion con apt y el log de"
    dato "diagnostico."
    dato "La contrasena se conserva salvo que uses --borrar-credenciales."
    if [ "$SIMULAR" -eq 0 ] && ! confirmar "Continuar"; then
        dato "Cancelado."
        return 1
    fi

    paso "1/8 Parar el gateway"
    if command -v proxy-off >/dev/null 2>&1; then
        run proxy-off --todo
    else
        run systemctl --user stop proxygw.service
        run systemctl --user disable proxygw.service
        if command -v gsettings >/dev/null 2>&1; then
            run gsettings set org.gnome.system.proxy mode 'none'
        fi
    fi

    paso "2/8 Hook de ~/.bashrc"
    if grep -qF '# >>> proxygw: variables del proxy local >>>' "$HOME/.bashrc" 2>/dev/null; then
        if [ "$SIMULAR" -eq 1 ]; then
            printf '  [simulado] quitar el bloque proxygw de ~/.bashrc\n'
        else
            cp -a "$HOME/.bashrc" "$HOME/.bashrc.bak-proxygw"
            sed -i '/^# >>> proxygw: variables del proxy local >>>$/,/^# <<< proxygw <<<$/d' "$HOME/.bashrc"
            dato "bloque quitado (copia en ~/.bashrc.bak-proxygw)"
        fi
    else
        dato "no habia hook"
    fi

    paso "3/8 Unidad systemd"
    run systemctl --user stop proxygw.service 2>/dev/null
    run systemctl --user disable proxygw.service 2>/dev/null
    run rm -f "$HOME/.config/systemd/user/proxygw.service"
    run systemctl --user daemon-reload

    paso "4/8 Ejecutables y GUI"
    run rm -f "$HOME/.local/bin/proxygw" \
             "$HOME/.local/bin/proxy-on" \
             "$HOME/.local/bin/proxy-off" \
             "$GUI_APP" "$GUI_PY" \
             "$DESKTOP_FILE" "$ICON_FILE"

    borrar_overrides_navegadores

    paso "6/8 Datos"
    run rm -f "$CFG_DIR/env" "$CFG_DIR/pid" "$CFG_DIR/proxygw.log"
    if [ -d "$GUI_VENV" ]; then
        run rm -rf "$GUI_VENV"
        dato "entorno virtual de la GUI borrado ($GUI_VENV)"
    fi
    if [ -e "$CFG_DIR/config" ]; then
        if [ "$BORRAR_CRED" -eq 1 ]; then
            run shred -u "$CFG_DIR/config"
            dato "contrasena borrada de forma segura"
        else
            dato "contrasena conservada en $CFG_DIR/config"
            dato "para borrarla: --borrar-credenciales, o la seccion 7.5"
        fi
    fi
    if [ "$SIMULAR" -eq 0 ]; then
        rmdir "$CFG_DIR" 2>/dev/null || true
    else
        printf '  [simulado] rmdir %s (si queda vacia)\n' "$CFG_DIR"
    fi

    paso "7/8 Integracion con apt (pide sudo)"
    if [ "$SIN_APT" -eq 1 ]; then
        dato "omitida por --sin-apt"
    elif [ -e "$APT_SCRIPT" ] || [ -e "$APT_CONF" ] || [ -e "$LOG" ]; then
        run_root rm -f "$APT_SCRIPT" "$APT_CONF" "$APT_VIEJO"
        run_root rm -f "$LOG"
    else
        dato "no estaba instalada"
    fi

    paso "8/8 Comprobacion"
    if [ "$SIMULAR" -eq 1 ]; then
        dato "simulacion terminada; no se comprueba nada"
        return 0
    fi
    local problemas=0 f id
    for f in "$HOME/.local/bin/proxygw" "$HOME/.local/bin/proxy-on" \
             "$HOME/.local/bin/proxy-off" \
             "$HOME/.config/systemd/user/proxygw.service" \
             "$GUI_APP" "$GUI_PY" "$DESKTOP_FILE" "$ICON_FILE"; do
        if [ -e "$f" ]; then aviso "sigue existiendo $f"; problemas=1; fi
    done
    for id in $NAVEGADORES; do
        f="$APPS_USUARIO/$id"
        if [ -e "$f" ] && grep -qF "$MARCA_NAVEGADOR" "$f" 2>/dev/null; then
            aviso "sigue el override de navegador $f"; problemas=1
        fi
    done
    if [ -e "$APT_SCRIPT" ] || [ -e "$APT_CONF" ]; then
        aviso "sigue la integracion con apt"; problemas=1
    fi
    if ss -ltn 2>/dev/null | grep -q '127.0.0.1:3128'; then
        aviso "el puerto 3128 sigue ocupado"; problemas=1
    fi
    if [ "$problemas" -eq 0 ]; then
        dato "todo quitado; puerto 3128 libre"
        if [ -e "$CFG_DIR/config" ]; then
            dato "queda la contrasena en $CFG_DIR/config (a proposito)"
        fi
    fi
    return "$problemas"
}

if [ "$(id -u)" -eq 0 ]; then
    echo "No ejecutes este script con sudo ni como root." >&2
    echo "Hazlo con tu usuario; el pedira sudo solo para los dos archivos de apt." >&2
    exit 1
fi

case "$ACCION" in
    instalar)     instalar ;;
    desinstalar)  desinstalar ;;
    estado)       estado ;;
    *)
        echo "Uso: $0 instalar|desinstalar|estado [opciones]" >&2
        echo "Opciones: --sin-apt  --simular  --si  --borrar-credenciales" >&2
        echo "          --con-venv (crea el venv con PyQt6 para la GUI)" >&2
        exit 2
        ;;
esac
