# proxy-digest

Gateway local con autenticacion **Digest** para un proxy de red que exige
Digest, mas activacion/desactivacion del proxy del sistema y uso automatico
en **apt**. El gateway no tiene dependencias (Python 3, solo biblioteca
estandar); la interfaz grafica opcional usa **PyQt6**.

## El problema

El proxy de la red solo habla **Digest**. Muchas herramientas lo entienden
como cliente, pero no como intermediario: Squid solo ofrece Basic en
`cache_peer`, y `apt` solo sabe Basic. Resultado: `apt update`, npm o git se
quedan fuera aunque tu navegador funcione.

`proxygw` convierte ese proxy en un proxy local normal:

```text
aplicacion  --HTTP sin auth-->  127.0.0.1:3128  --407 + Digest-->  proxy externo
```

- Escucha solo en `127.0.0.1:3128` (configurable), nunca en la red local.
- Habla con el proxy externo, resuelve el `407`, calcula la respuesta Digest
  (RFC 2617 y RFC 7616: MD5, SHA-256 y variantes `-sess`) y reintenta.
- HTTPS sale por `CONNECT` y se tuneliza sin descifrar: el TLS sigue siendo
  extremo a extremo, el gateway solo ve el nombre del host.
- `apt` lo usa solo mientras esta escuchando, sin `sudo -E` ni variables.

## Arranque rapido

```bash
git clone https://github.com/melianjk/proxy-digest.git
cd proxy-digest

./proxygw-setup.sh instalar     # copia scripts y apt (pide sudo una vez)
proxy-on                        # arranca y prueba (HTTP 200 = correcto)
./proxygw-setup.sh estado       # resumen del estado
```

`proxy-on` pide host, puerto, usuario y contrasena la primera vez, sin
dependencias ni ficheros de ejemplo que editar.

Interfaz grafica (opcional):

```bash
./proxygw-setup.sh instalar --con-venv   # crea un venv con PyQt6, sin tocar el sistema
proxygw-gui                              # o desde el menu: Red -> proxygw
```

## Uso diario

| Comando | Que hace |
|---|---|
| `proxy-on` | Arranca el gateway, escribe el entorno, configura GNOME, anade el hook de `~/.bashrc` y prueba contra `https://example.com` |
| `proxy-on --no-hook` | Igual, sin tocar `~/.bashrc` |
| `proxy-off` | Apaga el proxy del sistema (GNOME y terminales nuevas); el gateway sigue vivo para apt |
| `proxy-off --todo` | Ademas para el gateway (apt ya no podra actualizar en esa red) |
| `./proxygw-setup.sh estado` | Estado del gateway, archivos, GNOME y decisiones de apt |
| `./proxygw-setup.sh desinstalar` | Quita todo y conserva la contrasena |

Si ejecutas `source proxy-on` o `source proxy-off`, ademas aplica los cambios
en la terminal actual.

## Interfaz grafica

`proxygw-gui` es una ventana PyQt6 sobre el mismo kit: muestra el estado y
lanza `proxy-on` / `proxy-off` como subprocesos. No reimplementa el gateway
ni la autenticacion, asi que CLI y GUI no pueden divergir, y el CLI sigue
funcionando si la GUI no esta instalada.

| Elemento | Para que |
|---|---|
| Indicador de estado | `PROXY ACTIVO`, `GATEWAY PARADO` o `SIN CONFIGURAR` |
| Estado | servicio systemd, puerto local, modo de GNOME, proxy externo e integracion con apt |
| Activar proxy | Ejecuta `proxy-on` y muestra su salida en el registro |
| Desactivar proxy del sistema | Ejecuta `proxy-off` (el gateway sigue para apt) |
| Parar gateway | Ejecuta `proxy-off --todo`, con confirmacion |
| Ajustes... | Host, puerto, usuario, contrasena, puerto local y `no_proxy` |
| Registro | Salida de los comandos y `journalctl --user -u proxygw.service` |

PyQt6 se puede instalar de dos formas:

```bash
sudo apt install python3-pyqt6               # via del sistema
./proxygw-setup.sh instalar --con-venv       # venv en ~/.local/share/proxygw/venv
```

El lanzador busca PyQt6 en `$PROXYGW_VENV`, `~/.local/share/proxygw/venv`,
`.venv` junto al repositorio, `$PROXYGW_PYTHON` y el `python3` del sistema,
en ese orden. Si no lo encuentra, lo explica y sale sin tocar nada.

## Estructura del repositorio

| Ruta | Que es |
|---|---|
| `bin/proxygw` | Gateway (Python 3, solo biblioteca estandar) |
| `bin/proxy-on` | Activador: servicio, entorno, GNOME, hook y prueba final |
| `bin/proxy-off` | Desactiva GNOME y el entorno; el gateway sigue para apt |
| `systemd/proxygw.service` | Unidad systemd de usuario |
| `apt/apt-proxy-auto` | Script que decide si apt usa el gateway |
| `apt/95proxy-auto.conf` | Configuracion de apt (`Proxy-Auto-Detect`) |
| `bin/proxygw-gui` | Lanzador de la interfaz grafica (elige el Python con PyQt6) |
| `bin/proxygw_gui.py` | Aplicacion PyQt6 |
| `desktop/proxygw-gui.desktop` | Entrada del menu de aplicaciones |
| `assets/proxygw.svg` | Icono |
| `proxygw-setup.sh` | Instalador / desinstalador automatico |
| `docs/manual-proxygw.md` | Manual completo: inventario, arquitectura, codigo y diagnostico |
| `docs/opciones-proxy-digest.md` | Por que esta solucion y no Squid ni otras librerias |

## Requisitos

- Linux con `bash` y `python3` (3.8 o superior).
- Opcional: systemd de usuario y GNOME (para el proxy del escritorio).
- Opcional: PyQt6 6.x solo para la interfaz grafica (`python3-pyqt6` en
  Ubuntu/Debian, o el venv que crea `instalar --con-venv`).
- Para la integracion con apt: Debian/Ubuntu con `apt` y `sudo`.

## Que toca el instalador

Solo dos archivos quedan fuera del directorio personal y necesitan `sudo`:

- `/usr/local/bin/apt-proxy-auto`
- `/etc/apt/apt.conf.d/95proxy-auto.conf`

Existen porque apt ejecuta la deteccion como usuario `_apt`, que no puede
atravesar `/home/usuario` ni `~/.local`. El resto vive en `~/.local/bin`,
`~/.config/systemd/user` y `~/.config/proxygw`.

Tambien crea lanzadores de usuario para los navegadores Chromium instalados
en `~/.local/share/applications` (sin sudo), para que respeten el proxy del
sistema en escritorios no GNOME.

## Notas

- El instalador **no arranca** el gateway: despues hay que ejecutar
  `proxy-on`.
- `proxy-off` apaga el proxy del sistema pero deja el gateway escuchando en
  loopback a proposito: apt solo habla Basic y esta red exige Digest, asi que
  lo necesita para actualizar. `proxy-off --todo` lo para del todo.
- La contrasena se guarda en `~/.config/proxygw/config` (600, carpeta 700) y
  solo se borra con `desinstalar --borrar-credenciales`.
- Con `--simular` puedes ver lo que harian el instalador o el desinstalador
  sin tocar nada. Con `--sin-apt` no toca nada fuera del home.
- La GUI necesita PyQt6; el gateway, `proxy-on`, `proxy-off` y apt no. Si
  desinstalas la GUI, todo lo demas sigue igual.
- Los textos y comentarios van **sin tildes a proposito**, para que se puedan
  copiar a una terminal o a un archivo de configuracion sin problemas de
  codificacion.

## Documentacion

- Manual completo: [`docs/manual-proxygw.md`](docs/manual-proxygw.md)
- Decision de diseno: [`docs/opciones-proxy-digest.md`](docs/opciones-proxy-digest.md)
