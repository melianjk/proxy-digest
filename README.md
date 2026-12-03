# proxy-digest

Gateway local con autenticacion **Digest** para un proxy de red que exige
Digest, mas activacion/desactivacion del proxy del sistema y uso automatico
en **apt**. Sin dependencias: Python 3 (biblioteca estandar), bash y systemd
de usuario.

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

## Estructura del repositorio

| Ruta | Que es |
|---|---|
| `bin/proxygw` | Gateway (Python 3, solo biblioteca estandar) |
| `bin/proxy-on` | Activador: servicio, entorno, GNOME, hook y prueba final |
| `bin/proxy-off` | Desactiva GNOME y el entorno; el gateway sigue para apt |
| `systemd/proxygw.service` | Unidad systemd de usuario |
| `apt/apt-proxy-auto` | Script que decide si apt usa el gateway |
| `apt/95proxy-auto.conf` | Configuracion de apt (`Proxy-Auto-Detect`) |
| `proxygw-setup.sh` | Instalador / desinstalador automatico |
| `docs/manual-proxygw.md` | Manual completo: inventario, arquitectura, codigo y diagnostico |
| `docs/opciones-proxy-digest.md` | Por que esta solucion y no Squid ni otras librerias |

## Requisitos

- Linux con `bash` y `python3` (3.8 o superior).
- Opcional: systemd de usuario y GNOME (para el proxy del escritorio).
- Para la integracion con apt: Debian/Ubuntu con `apt` y `sudo`.

## Que toca el instalador

Solo dos archivos quedan fuera del directorio personal y necesitan `sudo`:

- `/usr/local/bin/apt-proxy-auto`
- `/etc/apt/apt.conf.d/95proxy-auto.conf`

Existen porque apt ejecuta la deteccion como usuario `_apt`, que no puede
atravesar `/home/usuario` ni `~/.local`. El resto vive en `~/.local/bin`,
`~/.config/systemd/user` y `~/.config/proxygw`.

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
- Los textos y comentarios van **sin tildes a proposito**, para que se puedan
  copiar a una terminal o a un archivo de configuracion sin problemas de
  codificacion.

## Documentacion

- Manual completo: [`docs/manual-proxygw.md`](docs/manual-proxygw.md)
- Decision de diseno: [`docs/opciones-proxy-digest.md`](docs/opciones-proxy-digest.md)
