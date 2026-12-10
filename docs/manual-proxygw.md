# proxygw - Manual completo

Gateway local con autenticacion **Digest** para un proxy externo, mas su
integracion automatica con **apt**.

| Dato | Valor |
|---|---|
| Equipo | Ubuntu, usuario `melian` |
| Software | Python 3.12.3 (solo biblioteca estandar), bash, curl 8.5.0, systemd de usuario, GNOME (gsettings) |
| Fecha | 1 de diciembre de 2026 |
| Version | gateway del 30 de noviembre de 2026, integracion con apt y parada limpia del 1 de diciembre |
| Documento | `manual-proxygw.md` (Markdown) |
| Complemento | `opciones-proxy-digest.md`, en esta misma carpeta: por que se descartaron Squid y las librerias de PyPI |

> Los textos y los comentarios del codigo van **sin tildes a proposito**: asi
> el documento se puede copiar a una terminal o a un archivo de configuracion
> sin problemas de codificacion, y los scripts funcionan en cualquier locale.

---

## Indice

1. [Que es y que problema resuelve](#1-que-es-y-que-problema-resuelve)
2. [Donde se instalo (inventario exacto)](#2-donde-se-instalo-inventario-exacto)
3. [Arquitectura y recorrido de una peticion](#3-arquitectura-y-recorrido-de-una-peticion)
4. [La autenticacion Digest, en detalle](#4-la-autenticacion-digest-en-detalle)
5. [Credenciales y archivo de configuracion](#5-credenciales-y-archivo-de-configuracion)
6. [Uso diario](#6-uso-diario)
7. [Como desinstalarlo](#7-como-desinstalarlo)
8. [Como reinstalarlo o moverlo a otro equipo](#8-como-reinstalarlo-o-moverlo-a-otro-equipo)
9. [Codigo fuente completo](#9-codigo-fuente-completo)
10. [Diagnostico](#10-diagnostico)
11. [Limitaciones conocidas](#11-limitaciones-conocidas)
12. [Anexo: comprobaciones manuales](#12-anexo-comprobaciones-manuales)
13. [Registro de cambios](#13-registro-de-cambios)

---

## 1. Que es y que problema resuelve

El proxy de la red corporativa exige autenticacion HTTP **Digest**. Muchas
herramientas (y Squid como intermediario) solo saben hablar Digest hacia el
cliente, no hacia el proxy padre: Squid unicamente ofrece Basic en
`cache_peer`, y ninguna libreria de Python de las probadas resuelve el 407
Digest dentro del tunel CONNECT que usa HTTPS.

`proxygw` es un gateway diminuto, escrito en Python sin dependencias, que:

- escucha solo en la interfaz local `127.0.0.1`, puerto `3128` (configurable);
- acepta de las aplicaciones peticiones HTTP normales (sin autenticacion);
- habla con el proxy externo, recibe el `407`, calcula la respuesta Digest y
  reintenta; a partir de ahi reenvia el trafico;
- para HTTPS abre un tunel `CONNECT` y lo deja pasar cifrado de extremo a
  extremo: el gateway nunca ve el contenido TLS, solo el nombre del host;
- se activa con `proxy-on` y se desactiva con `proxy-off`; `proxy-off` apaga
  el proxy del sistema pero **deja el gateway vivo** para que apt siga
  funcionando, y `proxy-off --todo` lo para del todo;
- desde el 1 de diciembre, **apt lo usa automaticamente**: si el gateway esta
  escuchando pasa por el, y si no intenta salir directo (seccion
  [6.6](#66-apt-automatico-sin-sudo--e)). No hacen falta variables ni
  `sudo -E`.

En una frase: convierte un proxy "solo Digest" en un proxy local comun que
cualquier programa entiende, sin instalar paquetes: unos scripts en el home y
dos archivos de apt que necesitan `sudo` una sola vez.

---

## 2. Donde se instalo (inventario exacto)

### 2.1 Archivos en el directorio personal

| Ruta | Permisos | Bytes | Funcion |
|---|---:|---:|---|
| `~/.local/bin/proxygw` | 755 | 13659 | Gateway Python (asyncio, solo stdlib) |
| `~/.local/bin/proxy-on` | 755 | 6800 | Activador: arranca, escribe entorno, GNOME, hook, prueba final |
| `~/.local/bin/proxy-off` | 755 | 3564 | Desactivador: apaga GNOME y entorno; el gateway sigue para apt |
| `~/.config/systemd/user/proxygw.service` | 644 | 326 | Unidad systemd de usuario (instalada, **no enabled**) |
| `~/.config/proxygw/` | 700 | - | Carpeta privada de datos |
| `~/.config/proxygw/config` | 600 | - | Credenciales del proxy externo (se crea en el primer `proxy-on`) |
| `~/.config/proxygw/env` | 644 | - | Variables `http_proxy` para las terminales (lo crea `proxy-on`, lo borra `proxy-off`) |
| `~/.config/proxygw/pid` | 644 | - | Solo en modo sin systemd: pid del proceso |
| `~/.config/proxygw/proxygw.log` | 644 | - | Solo en modo sin systemd: log del gateway |
| `~/.bashrc` | - | - | Bloque entre los marcadores `# >>> proxygw: variables del proxy local >>>` y `# <<< proxygw <<<` |

### 2.1b Interfaz grafica (opcional)

| Ruta | Permisos | Funcion |
|---|---:|---|
| `~/.local/bin/proxygw-gui` | 755 | Lanzador: elige el Python con PyQt6 y arranca la ventana |
| `~/.local/bin/proxygw_gui.py` | 644 | Aplicacion PyQt6 |
| `~/.local/share/applications/proxygw-gui.desktop` | 644 | Entrada del menu de aplicaciones |
| `~/.local/share/icons/hicolor/scalable/apps/proxygw.svg` | 644 | Icono |
| `~/.local/share/proxygw/venv/` | - | Solo con `instalar --con-venv`: entorno virtual con PyQt6 |

La GUI no reimplementa nada: lee y escribe
`~/.config/proxygw/config` y ejecuta `proxy-on` / `proxy-off`, los mismos
que el CLI. Si se desinstala la GUI, el gateway sigue funcionando igual.

### 2.2 Archivos fuera del home (integracion con apt)

Son los unicos que necesitan `sudo`, y existen por una razon concreta: apt
ejecuta su script de deteccion como usuario `_apt`, que **no puede atravesar**
`/home/melian` (750) ni `~/.local` (700). Ver seccion
[6.6](#66-apt-automatico-sin-sudo--e).

| Ruta | Propietario | Permisos | Bytes | Funcion |
|---|---|---|---:|---:|---|
| `/usr/local/bin/apt-proxy-auto` | `root:root` | 755 | 1273 | Decide si apt usa el gateway o va directo |
| `/etc/apt/apt.conf.d/95proxy-auto.conf` | `root:root` | 644 | 385 | Le dice a apt que ejecute ese script |

### 2.3 Estado en GNOME (dconf)

No son archivos del proyecto, pero forman parte del estado que cambia
`proxy-on`:

| Clave | Valor con proxy | Valor sin proxy |
|---|---|---|
| `org.gnome.system.proxy mode` | `manual` | `none` |
| `org.gnome.system.proxy.http host` / `port` | `127.0.0.1` / `3128` | - |
| `org.gnome.system.proxy.https host` / `port` | `127.0.0.1` / `3128` | - |
| `org.gnome.system.proxy ignore-hosts` | lista de `no_proxy` | - |

### 2.4 Notas sobre la instalacion

- Los tres scripts se instalan con permisos **755** (ejecutables por el
  usuario; mas estricto que 775). Las copias del kit pueden tener 775: el
  instalador las normaliza a 755.
- El bloque de `~/.bashrc` **esta ahora mismo puesto** (lo anade `proxy-on`).
- `~/.local/bin` ya estaba en el `PATH` (definido en `~/.profile` y en
  `~/.bashrc`), por eso los comandos se invocan sin ruta.
- El servicio systemd se puede arrancar y parar, pero **no** se hizo
  `systemctl --user enable`: no arranca solo al iniciar sesion. Lo arranca
  `proxy-on` y lo para `proxy-off --todo`; `proxy-off` solo desactiva el
  proxy del sistema y deja el gateway escuchando para apt.
- La contrasena del proxy vive unicamente en `~/.config/proxygw/config`
  (600, carpeta 700). No esta en el codigo ni en los scripts.
- Los dos archivos de apt se instalan con `proxygw-setup.sh instalar`
  (seccion [8.1](#81-en-el-mismo-equipo)) y se quitan con la desinstalacion
  (seccion [7.4](#74-ejecutables-y-integracion-con-apt)).
- Esta carpeta (`~/Escritorio/proxy-digest`) es ademas el **kit instalable**:
  contiene los archivos y `proxygw-setup.sh` (seccion
  [6.7](#67-el-kit-y-proxygw-setupsh)).

---

## 3. Arquitectura y recorrido de una peticion

### 3.1 Esquema

```text
   +----------------+     HTTP sin auth      +---------------------+
   |  Aplicacion    |  --------------------> |  proxygw            |
   |  (curl, apt,   |     127.0.0.1:3128     |  (Python, asyncio)  |
   |   navegador,   |  <-------------------- |                     |
   |   npm, git...) |                        +----------+----------+
   +----------------+                                   |
                                                        | 407 -> reintento
                                                        | con Digest
                                                        v
                                            +---------------------+
                                            |  Proxy externo      |
                                            |  host:puerto        |
                                            |  (exige Digest)     |
                                            +----------+----------+
                                                       |
                                                       v
                                                  Internet
```

apt entra por el mismo sitio que curl o el navegador: no hay un camino
especial, solo un cliente mas que apunta a `127.0.0.1:3128`.

### 3.2 Que ocurre con una peticion HTTPS (lo normal)

1. La aplicacion abre una conexion TCP a `127.0.0.1:3128` y envia
   `CONNECT ejemplo.com:443 HTTP/1.1`.
2. `proxygw` abre una conexion nueva al proxy externo y le pasa ese mismo
   CONNECT, sin credenciales.
3. El proxy externo contesta `407 Proxy Authentication Required` con una
   cabecera `Proxy-Authenticate: Digest realm=..., nonce=..., qop=auth...`.
4. `proxygw` calcula la respuesta Digest para el metodo `CONNECT` y la URI
   `ejemplo.com:443`, cierra esa conexion y repite el CONNECT en una conexion
   nueva, ahora con `Proxy-Authorization: Digest ...`.
5. Si el proxy contesta `200`, `proxygw` responde a la aplicacion
   `HTTP/1.1 200 Connection established` y a partir de ahi copia bytes en los
   dos sentidos (tunel). El TLS se negocia entre la aplicacion y el servidor
   final: el gateway no descifra nada.
6. Si el proxy vuelve a contestar `407` (credenciales malas), `proxygw` no
   insiste mas y devuelve a la aplicacion un `502` con el motivo en texto
   plano. Nunca deja a la aplicacion en un bucle de autenticacion.

### 3.3 Que ocurre con una peticion HTTP plana (http://...)

1. La aplicacion envia la peticion con URI absoluta, por ejemplo
   `GET http://ejemplo.com/ HTTP/1.1`.
2. `proxygw` la reenvia tal cual (quitando cabeceras locales como
   `Proxy-Connection` y `Connection`) y con `Connection: close`.
3. Si llega un `407`, calcula el Digest para ese metodo y esa URI absoluta, y
   repite la peticion con la cabecera `Proxy-Authorization`.
4. Con la respuesta buena, copia la cabecera de estado y el cuerpo a la
   aplicacion y cierra.

### 3.4 Detalles de implementacion

- Servidor asincrono: `asyncio.start_server`; una corrutina por conexion. Cada
  peticion se atiende independientemente y un error en una no tumba el proceso
  (captura generica en `handle_client`).
- Limite de cabecera: 64 KiB (`MAX_HEAD`), tiempo maximo de espera 30 s
  (`HEAD_TIMEOUT`) tanto para la cabecera como para el cuerpo.
- Cuerpo de peticion: se lee solo si hay `Content-Length`.
  `Transfer-Encoding: chunked` en la peticion no esta soportado (seccion 11).
- Sin keep-alive hacia el proxy padre: se usa `Connection: close` por
  peticion, lo que simplifica el codigo a cambio de abrir mas conexiones.
- Solo escucha en la direccion indicada en `LISTEN` (por defecto
  `127.0.0.1:3128`): no queda expuesto a la red local.
- El nonce del reto se recuerda en un contador en memoria para incrementar
  `nc` si el proxy reutiliza el mismo nonce; con nonces nuevos el contador de
  cada uno empieza en 1.
- Senales: `SIGINT` y `SIGTERM` paran el servidor de forma ordenada (asi lo
  para systemd). Antes de salir cierra el servidor y cancela las conexiones
  abiertas: un tunel vivo no retrasa el apagado.

### 3.5 Por que no Squid

Squid como `cache_peer` solo admite autenticacion Basic contra el padre
(`login=usuario:clave`, `login=PASS`, `login=PASSTHRU`, `login=NEGOTIATE`).
Como el proxy externo exige Digest, no hay forma de configurarlo. El detalle y
las alternativas descartadas (`requests-toolbelt`, `requests_digest_proxy`,
`proxy.py`, `pproxy`, `ssproxy`) estan en `opciones-proxy-digest.md`.

---

## 4. La autenticacion Digest, en detalle

Implementada en `proxygw` en las funciones `parse_challenge()`,
`_pick_algorithm()`, `_next_nc()` y `build_digest()`. Sigue RFC 2617 (Digest
clasico) y RFC 7616 (SHA-256 y `-sess`).

### 4.1 Cabecera del reto que envia el proxy

```http
Proxy-Authenticate: Digest realm="proxy", nonce="abc123",
                           qop="auth", algorithm=MD5, opaque="xyz"
```

`parse_challenge()` separa el esquema (`digest`) y los parametros con la
expresion regular `(\w+)\s*=\s*(?:"([^"]*)"|([^,\s]+))`, que acepta valores
entre comillas o sin ellas. Todo se normaliza a minusculas.

### 4.2 Calculo de la respuesta

```text
H(x)      = MD5(x) o SHA-256(x) en hexadecimal, segun "algorithm".
HA1       = H(usuario:realm:contrasena)
            si el algoritmo termina en "-sess":
            HA1 = H(HA1:nonce:cnonce)
HA2       = H(metodo:uri)          (uri = la del reto: ruta absoluta para
                                    HTTP, "host:puerto" para CONNECT)

Con qop=auth (el caso normal):

    response = H(HA1:nonce:nc:cnonce:auth:HA2)

Sin qop (Digest antiguo, RFC 2069):

    response = H(HA1:nonce:HA2)
```

- `nc`: contador de uso del nonce en 8 digitos hexadecimales (`00000001`,
  `00000002`, ...), uno por nonce.
- `cnonce`: valor aleatorio de 16 caracteres hex (`secrets.token_hex(8)`),
  nuevo en cada respuesta.
- `opaque`: si el reto lo incluye, se devuelve tal cual.

### 4.3 Cabecera que se envia

```http
Proxy-Authorization: Digest username="usuario", realm="proxy",
    nonce="abc123", uri="ejemplo.com:443", response="...",
    algorithm=MD5, qop=auth, nc=00000001, cnonce="...",
    opaque="xyz"
```

- MD5 va implicito: solo se escribe `algorithm=` cuando el reto pide SHA-256
  o cuando el algoritmo es `-sess`; asi se evita enviar MD5 explicito a un
  servidor estricto que no lo espera.
- No se soporta `qop=auth-int` (requiere hashear el cuerpo) ni NTLM/Kerberos:
  si el proxy pide otro esquema, `digest_header_or_fail()` lanza un error y la
  aplicacion recibe un `502` con el motivo.

### 4.4 Validacion hecha durante el desarrollo

Vector oficial de RFC 2617 (usuario Mufasa, realm `testrealm@host.com`,
contrasena `Circle Of Life`, nonce
`dcd98b7102dd2f0e8b11d0f600bfb0c093`, cnonce `0a4f113b`, nc `00000001`,
`GET /dir/index.html`): el calculo produjo
`response=6629fae49393a05397450978507c4ef1`, que es el valor del RFC. Es
decir, la parte criptografica esta comprobada contra el documento oficial.

---

## 5. Credenciales y archivo de configuracion

### 5.1 Donde

```text
~/.config/proxygw/config        (permisos 600, carpeta 700)
```

Se puede apuntar a otro archivo con la variable de entorno `PROXYGW_CONFIG`,
util para pruebas: `PROXYGW_CONFIG=/tmp/prueba.conf proxygw`.

### 5.2 Formato (clave=valor, una por linea)

```ini
# proxygw - datos del proxy externo (NO compartir este archivo)
PROXY_HOST=proxy.empresa.com
PROXY_PORT=8080
PROXY_USER=usuario
PROXY_PASS=secreto
LISTEN=127.0.0.1:3128
NO_PROXY=localhost,127.0.0.1,::1,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16
```

Claves obligatorias: `PROXY_HOST`, `PROXY_PORT`, `PROXY_USER`, `PROXY_PASS`.
Si falta alguna, `proxygw` termina con un mensaje claro. `LISTEN` es opcional
(por defecto `127.0.0.1:3128`). `NO_PROXY` solo lo usan los scripts, no el
gateway.

### 5.3 Como se crea

La primera vez que se ejecuta `proxy-on`, si el archivo no existe, se pregunta
por consola: host, puerto del proxy, usuario, contrasena (sin eco), puerto
local del gateway y lista de exclusion. Se escribe con `umask 077` y luego
`chmod 600`. Las siguientes veces no pregunta nada.

### 5.4 Cambiar de usuario o contrasena

Opcion rapida: editar el archivo y volver a activar.

```bash
nano ~/.config/proxygw/config
proxy-off && proxy-on
```

O borrar el archivo y dejar que pregunte de nuevo:

```bash
proxy-off
shred -u ~/.config/proxygw/config
proxy-on
```

### 5.5 Variables que se exportan a las terminales

`~/.config/proxygw/env` contiene:

```bash
export http_proxy="http://127.0.0.1:3128"
export https_proxy="$http_proxy"
export ftp_proxy="$http_proxy"
export HTTP_PROXY="$http_proxy"
export HTTPS_PROXY="$http_proxy"
export no_proxy="localhost,127.0.0.1,::1,..."
export NO_PROXY="$no_proxy"
```

El bloque de `~/.bashrc` lo carga si existe, asi que las terminales nuevas ya
lo tienen. En la terminal actual hay que hacer
`source ~/.config/proxygw/env` (o haber ejecutado `source proxy-on`).

---

## 6. Uso diario

### 6.1 Activar

```bash
proxy-on
```

Hace, en este orden: lee o pide la configuracion; comprueba que el proxy
externo pide Digest (cabecera `Proxy-Authenticate` con curl); arranca el
servicio systemd (o usa `nohup` si no hay systemd de usuario), para que tome
la version instalada; espera a que el
puerto este escuchando (hasta 10 s); escribe `~/.config/proxygw/env`; pone
GNOME en modo manual; anade el bloque de `~/.bashrc` si falta; y hace una
prueba real contra `https://example.com`. Al final imprime el codigo HTTP
obtenido: `200` significa que el Digest funciona.

```bash
proxy-on --no-hook     # activa sin tocar ~/.bashrc
source proxy-on        # ademas exporta las variables en esa terminal
```

### 6.2 Desactivar

```bash
proxy-off
```

Desactiva el proxy **del sistema**: pone GNOME en `none` y borra
`~/.config/proxygw/env`, para que las terminales nuevas salgan sin proxy.

Pero **el gateway sigue escuchando** en `127.0.0.1:3128`, inactivo salvo que
algo lo llame. Es a proposito: apt solo sabe autenticarse con Basic y el proxy
externo exige Digest, asi que necesita el gateway incluso cuando tu has
apagado el proxy del escritorio (seccion
[6.6](#66-apt-automatico-sin-sudo--e)). Escucha solo en loopback y no procesa
nada si nadie lo usa.

Para pararlo tambien:

```bash
proxy-off --todo
```

`--todo` (o `--gateway`) desactiva el proxy del sistema **y** para el servicio;
espera a que el puerto quede libre y lo comprueba. A partir de ahi apt ya no
puede actualizar en esta red hasta que vuelvas a ejecutar `proxy-on`.

```bash
source proxy-off      # ademas hace unset en la terminal actual
proxy-off --help      # recordatorio de las dos formas
```

`proxy-off` **no borra la contrasena**. Para eso esta la desinstalacion
(seccion 7).

### 6.3 Ver estado

```bash
systemctl --user status proxygw.service      # estado del servicio
ss -ltn | grep 3128                          # puerto a la escucha
journalctl --user -u proxygw.service -n 30   # ultimas peticiones
journalctl --user -u proxygw.service -f      # seguirlas en vivo
gsettings get org.gnome.system.proxy mode    # 'manual' o 'none'
grep -c proxygw ~/.bashrc                    # si hay hook (>=1)
curl -sI -x http://127.0.0.1:3128 https://example.com | head -1
```

Resumen de todo (incluidos los archivos de apt y las ultimas decisiones de
apt), desde la carpeta del kit:

```bash
cd ~/Escritorio/proxy-digest
./proxygw-setup.sh estado
```

### 6.4 Arranque manual (sin los scripts)

```bash
~/.local/bin/proxygw
```

Lee `~/.config/proxygw/config` y se queda en primer plano: util para depurar
(los errores salen por pantalla). `Ctrl+C` lo para.

### 6.5 Programas concretos

- **curl**: respeta `http_proxy`/`https_proxy`. Directo y explicito:

  ```bash
  curl -I -x http://127.0.0.1:3128 https://example.com
  ```

- **apt**: ya va solo por el gateway, sin `sudo -E` ni variables. Ver
  [6.6](#66-apt-automatico-sin-sudo--e).
- **git**: lee `http_proxy`; con HTTPS funciona a traves del tunel.
- **npm**: lee `http_proxy`/`https_proxy` del entorno.
- **docker**: hay que configurarlo aparte (`daemon.json` o
  `~/.docker/config.json` con `proxies`), no basta la variable.
- **navegador GNOME/Firefox**: el modo manual de GNOME lo aplica; Firefox en
  algunas versiones usa su propia configuracion de red.
- **aplicaciones con interfaz grafica lanzadas desde el menu**: toman el proxy
  de GNOME, no las variables de shell.

### 6.6 apt: automatico, sin `sudo -E`

apt con `sudo` no hereda `http_proxy` (sudo limpia el entorno) y, ademas, el
usuario `_apt` con el que apt descarga **no puede entrar** en `/home/melian`
(750) ni en `~/.local` (700). Por eso la integracion no usa variables: usa la
directiva `Acquire::{http,https}::Proxy-Auto-Detect`, que apt ejecuta una vez
por cada URI justo antes de conectar.

#### Archivos

`/etc/apt/apt.conf.d/95proxy-auto.conf` (root:root 644):

```text
Acquire::http::Proxy-Auto-Detect  "/usr/local/bin/apt-proxy-auto";
Acquire::https::Proxy-Auto-Detect "/usr/local/bin/apt-proxy-auto";
```

`/usr/local/bin/apt-proxy-auto` (root:root 755, `sh`, 38 lineas):

- si `127.0.0.1:3128` acepta conexion, imprime `http://127.0.0.1:3128` y apt
  pasa por el gateway;
- si no, no imprime nada y apt va directo;
- sale siempre con `0` para no romper apt si algo falla;
- deja rastro en `/tmp/apt-proxy-auto.log`.

El codigo completo esta en [9.5](#95-usrlocalbinapt-proxy-auto).

#### Por que en `/usr/local/bin` y no en el home

apt ejecuta el comando de deteccion con el usuario `_apt` (uid 42) cuando
corre como root. `_apt` no puede atravesar `/home/melian` (750) ni `~/.local`
(700): un script dentro del home falla en silencio. `/usr/local/bin` es
`root:root 755` y si es accesible. El script, ademas, **no lee nada de
`/home`**: el puerto esta fijado dentro (`LISTEN=127.0.0.1:3128`).

#### Evidencia de que funciona

Prueba real con `sudo apt-get update` (equivalente a `sudo apt update`):

- apt llamo al script **4 veces** (una por URI) y el log mostro
  `uid=42 ... -> proxy`;
- la descarga termino con `exit=0` y 14,9 MB;
- las cabeceras de respuesta mostraban la cadena corporativa
  (`Via: 1.1 proxy1-ad`, `X-Cache: HIT from proxy1-ad`), es decir, el trafico
  salio por el gateway local hacia el proxy externo.

Prueba del caso contrario, parando el gateway unos segundos:

- el script registro `uid=42 ... -> direct` y no imprimio proxy;
- apt intento salir directo y fallo con
  `Could not connect to archive.ubuntu.com:80 (10.30.1.34), connection timed out`.

Ese fallo es de la red (la salida directa esta interceptada), no del script:
solo ocurre si el gateway no esta escuchando, por ejemplo tras
`proxy-off --todo`.

#### Con el proxy del sistema apagado

`proxy-off` no para el gateway: solo quita GNOME y el archivo `env`. El puerto
sigue a la escucha y `apt-proxy-auto` sigue imprimiendo
`http://127.0.0.1:3128`, asi que apt continua actualizando aunque tu hayas
"apagado el proxy". Comprobado: tras `proxy-off`, la ejecucion directa de
`/usr/local/bin/apt-proxy-auto http://archive.ubuntu.com/...` devolvio
`http://127.0.0.1:3128` con codigo 0.

La unica forma de que apt deje de usar el gateway es pararlo del todo
(`proxy-off --todo`) o desinstalarlo. En esta red, sin gateway, apt no puede
actualizar: la salida directa esta interceptada. Es la contrapartida de no
poder hablar Digest.

#### Comprobar

```bash
apt-config dump | grep -i Auto-Detect        # deben salir las dos lineas
sudo apt update
tail -3 /tmp/apt-proxy-auto.log              # busca "uid=42 ... -> proxy"
```

`uid=42` es `_apt`: si aparece, el script corre donde debe. Si el log no
existe, ejecuta `sudo apt update` una vez: lo crea `_apt` en la primera
llamada.

Diagnostico completo de apt en [10.9](#109-apt-casos-concretos).

#### Detalles que cuestan un rato descubrir

- **No crees el log a mano como `melian`.** El kernel
  (`fs.protected_regular`) impide que `_apt` escriba en un archivo de `/tmp`
  que ya existe y es de otro usuario; apt lo muestra como
  `cannot create /tmp/apt-proxy-auto.log: Permission denied`. El script ya
  ignora ese error; si quieres borrar el log, hazlo con `sudo`.
- **El log vive en `/tmp`** y desaparece al reiniciar. Los dos archivos de la
  integracion no: sobreviven.
- **El puerto esta fijado dentro del script** (`LISTEN=127.0.0.1:3128`). Si
  cambias el puerto del gateway (seccion 8.3), edita tambien el script y
  reinstalalo.
- **El nombre del drop-in termina en `.conf`**: apt lee los archivos de
  `apt.conf.d` que acaban en `.conf` o que no tienen punto en el nombre. Se
  usa `.conf` por claridad. El antiguo `95proxy-auto` (sin `.conf`, apuntando
  al home) se elimina al instalar.
- **El script no arranca el gateway**: solo decide. Con `proxy-off` normal
  el gateway sigue escuchando y apt lo usa; solo si esta parado
  (`proxy-off --todo`) apt va directo.

### 6.7 El kit y `proxygw-setup.sh`

Esta carpeta es un kit completo y reproducible:

| Archivo | Que es |
|---|---|
| `bin/proxygw` | Gateway (Python) |
| `bin/proxy-on` | Activador |
| `bin/proxy-off` | Desactiva GNOME y el entorno; el gateway sigue para apt |
| `systemd/proxygw.service` | Unidad systemd |
| `apt/apt-proxy-auto` | Script de deteccion para apt |
| `apt/95proxy-auto.conf` | Configuracion de apt |
| `proxygw-setup.sh` | Instalador/desinstalador automatico |
| `bin/proxygw-gui` | Lanzador de la interfaz grafica (elige el Python con PyQt6) |
| `bin/proxygw_gui.py` | Aplicacion PyQt6 |
| `desktop/proxygw-gui.desktop` | Entrada del menu de aplicaciones |
| `assets/proxygw.svg` | Icono |
| `docs/manual-proxygw.md` | Este documento |
| `docs/opciones-proxy-digest.md` | Justificacion de diseno |

Uso:

```bash
cd ~/Escritorio/proxy-digest

./proxygw-setup.sh instalar       # instala todo (pide sudo para apt)
./proxygw-setup.sh estado         # resumen del estado actual
./proxygw-setup.sh desinstalar    # quita todo (pide confirmacion)
```

Opciones:

| Opcion | Donde | Efecto |
|---|---|---|
| `--simular` | instalar, desinstalar | Muestra lo que haria, sin tocar nada |
| `--sin-apt` | instalar, desinstalar | No toca `/usr/local/bin` ni `/etc/apt` (no pide sudo) |
| `--si` | desinstalar | No pregunta; conserva la contrasena |
| `--borrar-credenciales` | desinstalar | Borra `~/.config/proxygw/config` con `shred` |

Que hace `instalar`:

1. Comprueba que estan los archivos del kit y que existe `python3`.
2. Copia `proxygw`, `proxy-on`, `proxy-off` a `~/.local/bin` (755) y la
   unidad a `~/.config/systemd/user` (644); `daemon-reload`.
3. Copia la GUI (lanzador, aplicacion, `.desktop` e icono). Con `--con-venv`
   crea ademas `~/.local/share/proxygw/venv` e instala PyQt6 ahi; sin esa
   opcion solo avisa si falta PyQt6.
4. Con `sudo`, instala `apt-proxy-auto` (755 root:root) y el drop-in
   (644 root:root), y borra el `95proxy-auto` antiguo si existe.
5. Comprueba archivos, la GUI y que apt ve `Proxy-Auto-Detect`.
6. **No arranca el gateway**: el siguiente paso es `proxy-on`.

Que hace `desinstalar`:

1. `proxy-off --todo` (o para el servicio a mano).
2. Quita el bloque de `~/.bashrc` (con copia en `~/.bashrc.bak-proxygw`).
3. Para, deshabilita y borra la unidad; `daemon-reload`.
4. Borra los tres ejecutables y los archivos de la GUI (lanzador,
   aplicacion, `.desktop` e icono).
5. Borra `env`, `pid`, `proxygw.log` y el venv de la GUI; conserva `config`
   salvo `--borrar-credenciales`.
6. Con `sudo`, borra los dos archivos de apt y el log de diagnostico.
7. Comprueba que no queda nada y que el puerto 3128 esta libre.

El script **no se ejecuta con sudo**: pide sudo solo para los dos archivos de
apt. Rechaza ejecutarse como root para no tocar el home equivocado.

El codigo completo esta en [9.7](#97-proxygw-setupsh).

### 6.8 Interfaz grafica (`proxygw-gui`)

La GUI es una cara visible del mismo kit: lee y escribe
`~/.config/proxygw/config` y ejecuta `proxy-on` y `proxy-off` como
subprocesos. No reimplementa Digest ni el gateway, asi que CLI y GUI no
pueden comportarse distinto. Si la GUI falta o no arranca, todo lo de las
secciones anteriores sigue funcionando.

Arranque:

```bash
proxygw-gui
```

o desde el menu de aplicaciones (Red -> proxygw).

Que muestra y que permite:

| Elemento | Detalle |
|---|---|
| Indicador de estado | `PROXY ACTIVO`, `GATEWAY PARADO` o `SIN CONFIGURAR` |
| Servicio systemd | `activo`, `parado`, `en fallo` (via `systemctl --user is-active`) |
| Puerto local | Si `127.0.0.1:3128` acepta conexiones |
| Proxy del escritorio | Modo de GNOME: `manual` o `none` |
| Proxy externo | `host:puerto` y usuario configurados |
| Integracion con apt | Si estan los dos archivos de la seccion 6.6 |
| Activar proxy | Ejecuta `proxy-on` y muestra su salida |
| Desactivar proxy del sistema | Ejecuta `proxy-off` |
| Parar gateway | Ejecuta `proxy-off --todo` (pide confirmacion) |
| Ajustes... | Host, puerto, usuario, contrasena, puerto local y `no_proxy` |
| Registro | Salida de los comandos y `journalctl --user -u proxygw.service` |

Detalles utiles:

- **Credenciales**: los ajustes escriben `~/.config/proxygw/config` con
  permisos 600 y la carpeta 700, igual que `proxy-on`. La contrasena se
  muestra oculta, con un boton `Ver`.
- **No pide nada por consola**: la primera vez abre Ajustes en lugar de
  esperar entrada por teclado, que es lo que haria `proxy-on`.
- **Los botones se deshabilitan** mientras un comando esta en marcha, para no
  lanzar dos `proxy-on` a la vez. El estado se refresca solo cada 4 s y al
  terminar cada accion.
- **No exporta variables** en tus terminales: eso sigue siendo cosa de
  `proxy-on` y del bloque de `~/.bashrc`.

Requisitos e instalacion de PyQt6 (elige una via):

```bash
sudo apt install python3-pyqt6                 # via del sistema
./proxygw-setup.sh instalar --con-venv         # venv en ~/.local/share/proxygw/venv
```

El lanzador busca PyQt6 en este orden: `$PROXYGW_VENV`, `~/.local/share/proxygw/venv`,
`.venv` junto al repositorio, `$PROXYGW_PYTHON`, `python3` del sistema. Si no
lo encuentra, explica como instalarlo (con `zenity` si se abrio desde el
menu) y sale sin tocar nada.

Para depurar la ventana sin entorno grafico:

```bash
QT_QPA_PLATFORM=offscreen bin/proxygw-gui --check
```

---

## 7. Como desinstalarlo

Hay dos caminos: paso a paso (entiendes y controlas cada borrado) o de golpe
con `proxygw-setup.sh desinstalar` (seccion 7.6). Ambos conservan la
contrasena salvo que se pida borrarla.

### 7.1 Primero, desactivar

```bash
proxy-off --todo
```

Esto ya deja: servicio parado, puerto libre, GNOME en `none` y las variables
fuera de las terminales nuevas. Hace falta `--todo`: `proxy-off` a secas deja
el gateway vivo a proposito para apt. Para limpiar la terminal actual a mano:

```bash
unset http_proxy https_proxy ftp_proxy HTTP_PROXY HTTPS_PROXY no_proxy NO_PROXY
```

### 7.2 Quitar el bloque de `~/.bashrc`

Busca los marcadores y borra el bloque entero (3 lineas, mas la linea en
blanco anterior):

```bash
grep -n 'proxygw' ~/.bashrc
```

```text
# >>> proxygw: variables del proxy local >>>
[ -f "$HOME/.config/proxygw/env" ] && . "$HOME/.config/proxygw/env"
# <<< proxygw <<<
```

Con `sed`, quitando desde la marca de inicio hasta la de fin:

```bash
sed -i '/^# >>> proxygw: variables del proxy local >>>$/,/^# <<< proxygw <<<$/d' ~/.bashrc
```

Comprueba despues: `grep -c proxygw ~/.bashrc` (debe dar 0).

### 7.3 Quitar la unidad de systemd

```bash
systemctl --user stop proxygw.service
systemctl --user disable proxygw.service      # por si se llego a habilitar
systemctl --user daemon-reload
rm -f ~/.config/systemd/user/proxygw.service
```

Si `systemctl` se queja de que la unidad no existe, ignoralo: significa que
ya no esta.

### 7.4 Ejecutables y integracion con apt

```bash
rm -f ~/.local/bin/proxygw ~/.local/bin/proxy-on ~/.local/bin/proxy-off
rm -f ~/.local/bin/proxygw-gui ~/.local/bin/proxygw_gui.py
rm -f ~/.local/share/applications/proxygw-gui.desktop
rm -f ~/.local/share/icons/hicolor/scalable/apps/proxygw.svg
rm -rf ~/.local/share/proxygw/venv
```

Comprueba que ya no se encuentran:

```bash
command -v proxy-on proxy-off proxygw        # no debe imprimir nada
hash -r                                      # limpia la cache de bash
```

Si instalaste la integracion con apt (seccion 6.6), quita tambien sus dos
archivos; es lo unico que necesita `sudo` para desinstalarse:

```bash
sudo rm -f /usr/local/bin/apt-proxy-auto /etc/apt/apt.conf.d/95proxy-auto.conf
sudo rm -f /tmp/apt-proxy-auto.log
```

Si desinstalas el gateway, quita tambien estos dos archivos: si el drop-in
queda apuntando a un script que ya no existe, apt dara error al actualizar.
Quitalos antes o despues de `proxy-off --todo`.

### 7.5 Borrar los datos, incluida la contrasena

```bash
rm -f ~/.config/proxygw/env ~/.config/proxygw/pid
rm -f ~/.config/proxygw/proxygw.log
```

La contrasena merece un borrado seguro (sobrescribe el contenido antes de
borrar; util si el disco no esta cifrado):

```bash
shred -u ~/.config/proxygw/config
```

Y despues la carpeta:

```bash
rmdir ~/.config/proxygw        # solo funciona si esta vacia
rm -rf ~/.config/proxygw       # si quedan restos
```

Importante: la contrasena tambien puede estar en:

- copias de seguridad o instantaneas del directorio personal;
- el historial de bash, si la escribiste en una orden (revisa
  `~/.bash_history`);
- editores que guardan respaldos (`~/.config/proxygw/config~` o `.swp`).

Revisa: `grep -rl 'PROXY_PASS' ~ 2>/dev/null`.

### 7.6 Todo de golpe (script de desinstalacion)

Desde la carpeta del kit:

```bash
cd ~/Escritorio/proxy-digest
./proxygw-setup.sh desinstalar
```

Pide confirmacion, hace copia de `~/.bashrc` antes de tocarlo y **conserva la
contrasena**. Para no preguntar:

```bash
./proxygw-setup.sh desinstalar --si
```

Para borrar tambien la contrasena:

```bash
./proxygw-setup.sh desinstalar --si --borrar-credenciales
```

Para ver antes lo que haria:

```bash
./proxygw-setup.sh desinstalar --simular
```

Que hace, en orden: `proxy-off --todo`; quita el hook de `~/.bashrc`; para,
deshabilita y borra la unidad; borra los ejecutables; borra `env`, `pid` y el
log del gateway; conserva o borra la contrasena; con `sudo`, borra los dos
archivos de apt y el log de diagnostico; y comprueba que el puerto 3128 quedo
libre. El codigo esta en [9.7](#97-proxygw-setupsh).

### 7.7 Comparar antes de borrar

Si dudas de que algo sea del gateway, mira que apunta a el:

```bash
readlink -f ~/.local/bin/proxy-on
head -5 ~/.local/bin/proxygw
ls -la ~/.config/proxygw/
```

Los tres ejecutables llevan en su primera linea el comentario que los
identifica (`proxygw: ...`, `proxy-on: ...`, `proxy-off: ...`).

### 7.8 Que NO hay que desinstalar

- **Squid**: se descarto como intermediario. Si en algun momento se instalo y
  quieres quitarlo, es un paquete aparte:

  ```bash
  systemctl stop squid; systemctl disable squid
  sudo apt purge squid squid-common squid-langpack
  sudo apt autoremove --purge
  sudo rm -rf /var/spool/squid /var/log/squid /run/squid.pid
  ```

- **Paquetes de Python**: `proxygw` usa solo la biblioteca estandar. Si
  instalaste `requests-toolbelt` para probarlo, no hace falta para nada:

  ```bash
  pip uninstall requests-toolbelt      # opcional
  ```

- **Nada mas en `/etc` o `/usr`**: los unicos archivos del proyecto fuera del
  home son los dos de apt de la seccion 7.4. No hay servicios de root ni
  paquetes instalados.

---

## 8. Como reinstalarlo o moverlo a otro equipo

### 8.1 En el mismo equipo

El kit de la carpeta lo hace todo:

```bash
cd ~/Escritorio/proxy-digest
./proxygw-setup.sh instalar
proxy-on
```

`instalar` copia los archivos a sus rutas, normaliza permisos, instala la
integracion con apt (pide `sudo` una vez), comprueba que apt ve
`Proxy-Auto-Detect` y **no arranca** el gateway: eso lo hace `proxy-on`.

Si el gateway ya estaba en marcha, `proxy-on` lo reinicia para que use la
version recien instalada (no hace falta pararlo antes).

Si quieres que arranque solo al iniciar sesion:

```bash
systemctl --user enable proxygw.service
```

(Con `enabled`, el servicio arranca al iniciar sesion aunque no ejecutes
`proxy-on`; `proxy-off --todo` lo para hasta el siguiente inicio. Para que
no vuelva, `systemctl --user disable proxygw.service`.)

Si no quieres tocar apt (por ejemplo, en una maquina sin apt):

```bash
./proxygw-setup.sh instalar --sin-apt
```

### 8.2 En otro equipo Linux

Requisitos: bash, curl, python3 (3.8 o superior), y opcionalmente systemd de
usuario y GNOME. Para la integracion con apt: apt (Debian/Ubuntu) y `sudo`.

1. Clona el repositorio entero (o copia la carpeta):

   ```bash
   git clone https://github.com/melianjk/proxy-digest.git
   cd proxy-digest
   ```

   El instalador espera la estructura del repo: `bin/`, `systemd/`, `apt/`.
   Si copias archivos sueltos, respeta esa estructura o `comprobar_kit`
   avisara de lo que falta.
2. Comprueba que `~/.local/bin` esta en el `PATH`:

   ```bash
   case ":$PATH:" in *":$HOME/.local/bin:"*) echo OK;; *) echo FALTA;; esac
   ```

   Si falta, anade a `~/.profile`:

   ```bash
   case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) PATH="$HOME/.local/bin:$PATH";; esac
   ```

3. Instala y activa:

   ```bash
   cd proxy-digest
   ./proxygw-setup.sh instalar
   proxy-on        # pide host, puerto, usuario y contrasena
   ```

4. Comprueba apt (si lo instalaste):

   ```bash
   apt-config dump | grep -i Auto-Detect
   sudo apt update
   tail -3 /tmp/apt-proxy-auto.log
   ```

Diferencias a tener en cuenta fuera de GNOME: `apply_gnome()` simplemente no
hace nada si no existe `gsettings`; en ese caso configura el proxy en tu
escritorio o en cada programa a mano, apuntando a `127.0.0.1:3128`.

Fuera de Debian/Ubuntu, `_apt` y `apt.conf.d` pueden no existir: usa
`instalar --sin-apt` y configura el proxy de tu gestor de paquetes a mano.

### 8.3 Cambiar el puerto local

Hay que cambiarlo en **dos** sitios:

1. `LISTEN` en `~/.config/proxygw/config` (por ejemplo
   `LISTEN=127.0.0.1:8080`). El resto de scripts y GNOME lo leen de ahi.
2. `LISTEN` dentro de `apt-proxy-auto` (esta fijado en el propio script porque
   `_apt` no puede leer el home). Edita la copia del kit y reinstala:

   ```bash
   cd ~/Escritorio/proxy-digest
   nano apt-proxy-auto          # cambia LISTEN=127.0.0.1:8080
   ./proxygw-setup.sh instalar
   ```

Despues, `proxy-on` (reinicia el gateway) y comprueba con `sudo apt update`.

### 8.4 Verificar la instalacion

```bash
cd ~/Escritorio/proxy-digest
./proxygw-setup.sh estado
proxy-on                     # debe terminar con HTTP 200
curl -sI -x http://127.0.0.1:3128 https://example.com | head -1
sudo apt update
tail -3 /tmp/apt-proxy-auto.log
```

---

## 9. Codigo fuente completo

Los archivos siguientes son copias **literales** de los instalados en este
equipo (volcados con el propio archivo, no reescritos a mano). Si recuperas
el gateway a partir de este documento, copia el contenido de cada bloque de
codigo y respeta la indentacion.

Los comentarios del codigo estan escritos sin tildes a proposito.

### 9.1 `~/.local/bin/proxygw`

- Tamano: 13659 bytes, 404 lineas, permisos 755.
- Lenguaje: Python 3 (solo biblioteca estandar).

```python
#!/usr/bin/env python3
"""proxygw - gateway local que resuelve autenticacion DIGEST contra un proxy padre.

Escucha en 127.0.0.1:3128 (configurable) y reenvia todo el trafico a
PROXY_HOST:PROXY_PORT resolviendo el 407 con Proxy-Authorization: Digest.
HTTPS pasa por CONNECT y se tuneliza sin descifrar: el TLS sigue siendo
extremo a extremo.

Config: ~/.config/proxygw/config  (o PROXYGW_CONFIG)
  PROXY_HOST=proxy.empresa.com
  PROXY_PORT=8080
  PROXY_USER=usuario
  PROXY_PASS=secreto
  LISTEN=127.0.0.1:3128

Solo usa la biblioteca estandar.
"""

from __future__ import annotations

import asyncio
import hashlib
import logging
import os
import re
import secrets
import signal
import sys

CONFIG_PATH = os.environ.get(
    "PROXYGW_CONFIG", os.path.expanduser("~/.config/proxygw/config")
)
HEAD_TIMEOUT = 30
MAX_HEAD = 64 * 1024

log = logging.getLogger("proxygw")


# ---------------------------------------------------------------------------
# Configuracion
# ---------------------------------------------------------------------------
def load_config(path: str = CONFIG_PATH) -> dict[str, str]:
    if not os.path.exists(path):
        sys.exit(f"proxygw: falta el archivo de configuracion {path}")
    cfg: dict[str, str] = {}
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, _, value = line.partition("=")
            cfg[key.strip().upper()] = value.strip().strip('"').strip("'")
    required = ("PROXY_HOST", "PROXY_PORT", "PROXY_USER", "PROXY_PASS")
    missing = [k for k in required if not cfg.get(k)]
    if missing:
        sys.exit(f"proxygw: faltan {', '.join(missing)} en {path}")
    if not cfg.get("LISTEN"):
        cfg["LISTEN"] = "127.0.0.1:3128"
    return cfg


# ---------------------------------------------------------------------------
# Digest (RFC 7616/2617)
# ---------------------------------------------------------------------------
_PARAM_RE = re.compile(r'(\w+)\s*=\s*(?:"([^"]*)"|([^,\s]+))')


def parse_challenge(header: str) -> tuple[str, dict[str, str]]:
    """'Digest realm="x", nonce="y", qop="auth"' -> ('digest', {...})"""
    scheme, _, rest = header.strip().partition(" ")
    params: dict[str, str] = {}
    for match in _PARAM_RE.finditer(rest):
        name = match.group(1).lower()
        value = match.group(2) if match.group(2) is not None else match.group(3)
        params[name] = value
    return scheme.lower(), params


_nc_counters: dict[str, int] = {}


def _next_nc(nonce: str) -> str:
    count = _nc_counters.get(nonce, 0) + 1
    _nc_counters[nonce] = count
    return f"{count:08x}"


def _pick_algorithm(algorithm: str | None):
    name = (algorithm or "MD5").strip().lower()
    if "sha-256" in name:
        return hashlib.sha256, "SHA-256", name.endswith("-sess")
    return hashlib.md5, None, name.endswith("-sess")


def build_digest(
    method: str,
    uri: str,
    params: dict[str, str],
    user: str,
    password: str,
    *,
    cnonce: str | None = None,
    nc: str | None = None,
) -> str:
    """Devuelve el valor de la cabecera Proxy-Authorization: Digest ..."""
    realm = params.get("realm", "")
    nonce = params.get("nonce", "")
    cnonce = cnonce or secrets.token_hex(8)
    nc = nc or _next_nc(nonce)

    hashfn, algo_name, sess = _pick_algorithm(params.get("algorithm"))

    def H(text: str) -> str:
        return hashfn(text.encode("utf-8")).hexdigest()

    ha1 = H(f"{user}:{realm}:{password}")
    if sess:
        ha1 = H(f"{ha1}:{nonce}:{cnonce}")
    ha2 = H(f"{method}:{uri}")

    qops = [q.strip().lower() for q in params.get("qop", "").split(",") if q.strip()]
    if "auth" in qops:
        response = H(f"{ha1}:{nonce}:{nc}:{cnonce}:auth:{ha2}")
    else:
        response = H(f"{ha1}:{nonce}:{ha2}")

    parts = [
        f'username="{user}"',
        f'realm="{realm}"',
        f'nonce="{nonce}"',
        f'uri="{uri}"',
        f'response="{response}"',
    ]
    if algo_name:
        parts.append(f"algorithm={algo_name}" + ("-sess" if sess else ""))
    if "auth" in qops:
        parts += ["qop=auth", f"nc={nc}", f'cnonce="{cnonce}"']
    if params.get("opaque"):
        parts.append(f'opaque="{params["opaque"]}"')

    return "Digest " + ", ".join(parts)


# ---------------------------------------------------------------------------
# Utilidades HTTP
# ---------------------------------------------------------------------------
async def read_head(reader: asyncio.StreamReader) -> tuple[bytes, int, dict[str, str]]:
    raw = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), HEAD_TIMEOUT)
    text = raw.decode("iso-8859-1")
    lines = text.split("\r\n")
    headers: dict[str, str] = {}
    for line in lines[1:]:
        if not line:
            continue
        name, _, value = line.partition(":")
        headers[name.strip().lower()] = value.strip()
    try:
        code = int(lines[0].split()[1])
    except (IndexError, ValueError):
        code = 0
    return raw, code, headers


def rebuild_request(
    start_line: str,
    headers: dict[str, str],
    body: bytes,
    extra: dict[str, str] | None = None,
) -> bytes:
    drop = {"proxy-authorization", "proxy-connection", "connection", "keep-alive"}
    lines = [start_line]
    for name, value in headers.items():
        if name in drop:
            continue
        lines.append(f"{name}: {value}")
    lines.append("Connection: close")
    for name, value in (extra or {}).items():
        lines.append(f"{name}: {value}")
    return ("\r\n".join(lines) + "\r\n\r\n").encode("iso-8859-1") + body


async def upstream_connect(cfg: dict[str, str]):
    return await asyncio.open_connection(
        cfg["PROXY_HOST"], int(cfg["PROXY_PORT"]), limit=MAX_HEAD
    )


def digest_header_or_fail(header: str, method: str, uri: str, cfg: dict[str, str]) -> str:
    scheme, params = parse_challenge(header)
    if scheme != "digest":
        raise RuntimeError(f"el proxy pide {scheme or 'un esquema desconocido'}, no digest")
    return build_digest(method, uri, params, cfg["PROXY_USER"], cfg["PROXY_PASS"])


# ---------------------------------------------------------------------------
# CONNECT (HTTPS)
# ---------------------------------------------------------------------------
async def handle_connect(target: str, creader, cwriter, cfg: dict[str, str]) -> None:
    auth: str | None = None
    for attempt in (1, 2):
        reader, writer = await upstream_connect(cfg)
        lines = [f"CONNECT {target} HTTP/1.1", f"Host: {target}"]
        if auth:
            lines.append(f"Proxy-Authorization: {auth}")
        writer.write(("\r\n".join(lines) + "\r\n\r\n").encode())
        await writer.drain()

        _, code, headers = await read_head(reader)
        if code == 200:
            cwriter.write(b"HTTP/1.1 200 Connection established\r\n\r\n")
            await cwriter.drain()
            log.info("CONNECT %s 200", target)
            await tunnel(creader, cwriter, reader, writer)
            return

        writer.close()
        if code == 407 and attempt == 1:
            try:
                auth = digest_header_or_fail(
                    headers.get("proxy-authenticate", ""), "CONNECT", target, cfg
                )
            except RuntimeError as exc:
                log.warning("CONNECT %s: %s", target, exc)
                await send_error(cwriter, 502, str(exc))
                return
            log.info("CONNECT %s 407 -> reintento con digest", target)
            continue

        log.warning("CONNECT %s fallo con %s", target, code or "respuesta invalida")
        await send_error(cwriter, 502, f"el proxy respondio {code}")
        return


async def tunnel(creader, cwriter, reader, writer) -> None:
    async def pipe(src, dst):
        try:
            while True:
                chunk = await src.read(65536)
                if not chunk:
                    break
                dst.write(chunk)
                await dst.drain()
        except (ConnectionError, asyncio.IncompleteReadError):
            pass
        finally:
            try:
                dst.close()
            except Exception:
                pass

    await asyncio.gather(pipe(creader, writer), pipe(reader, cwriter), return_exceptions=True)


# ---------------------------------------------------------------------------
# HTTP plano (peticiones con URI absoluta)
# ---------------------------------------------------------------------------
async def handle_http(start_line: str, headers: dict[str, str], body: bytes, cwriter, cfg) -> None:
    auth: str | None = None
    parts = start_line.split(" ")
    method, uri = parts[0], parts[1]

    for attempt in (1, 2):
        reader, writer = await upstream_connect(cfg)
        extra = {"Proxy-Authorization": auth} if auth else {}
        writer.write(rebuild_request(start_line, headers, body, extra))
        await writer.drain()

        head, code, rheaders = await read_head(reader)
        if code == 407 and attempt == 1:
            writer.close()
            try:
                auth = digest_header_or_fail(
                    rheaders.get("proxy-authenticate", ""), method, uri, cfg
                )
            except RuntimeError as exc:
                log.warning("%s %s: %s", method, uri, exc)
                await send_error(cwriter, 502, str(exc))
                return
            log.info("%s %s 407 -> reintento con digest", method, uri)
            continue

        log.info("%s %s %s", method, uri, code or "-")
        cwriter.write(head)
        await cwriter.drain()
        while True:
            chunk = await reader.read(65536)
            if not chunk:
                break
            cwriter.write(chunk)
            await cwriter.drain()
        writer.close()
        return


async def send_error(cwriter, code: int, message: str) -> None:
    reason = {502: "Bad Gateway"}.get(code, "Error")
    body = (message + "\n").encode()
    cwriter.write(
        (
            f"HTTP/1.1 {code} {reason}\r\n"
            f"Content-Type: text/plain; charset=utf-8\r\n"
            f"Content-Length: {len(body)}\r\n"
            "Connection: close\r\n\r\n"
        ).encode()
        + body
    )
    await cwriter.drain()


# ---------------------------------------------------------------------------
# Servidor
# ---------------------------------------------------------------------------
async def handle_client(creader, cwriter, cfg: dict[str, str]) -> None:
    try:
        head, _, headers = await read_head(creader)
        start_line = head.decode("iso-8859-1").split("\r\n", 1)[0]
        parts = start_line.split(" ")
        if len(parts) < 2:
            await send_error(cwriter, 502, "peticion invalida")
            return
        method, target = parts[0], parts[1]

        if method.upper() == "CONNECT":
            await handle_connect(target, creader, cwriter, cfg)
            return

        body = b""
        if "content-length" in headers:
            length = int(headers["content-length"])
            if length:
                body = await asyncio.wait_for(creader.readexactly(length), HEAD_TIMEOUT)
        await handle_http(start_line, headers, body, cwriter, cfg)
    except asyncio.IncompleteReadError:
        pass  # conexion abierta y cerrada sin peticion (sondeos de puerto)
    except asyncio.TimeoutError:
        log.warning("timeout esperando datos del cliente")
    except Exception as exc:  # noqa: BLE001 - el gateway no debe caerse por una peticion
        log.warning("error atendiendo peticion: %s", exc)
        try:
            await send_error(cwriter, 502, str(exc))
        except Exception:
            pass
    finally:
        try:
            cwriter.close()
        except Exception:
            pass


async def main() -> None:
    logging.basicConfig(
        level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s"
    )
    cfg = load_config()
    host, _, port = cfg["LISTEN"].partition(":")
    port = int(port or 3128)
    clients: set[asyncio.Task] = set()

    async def serve_client(reader, writer) -> None:
        task = asyncio.current_task()
        if task is not None:
            clients.add(task)
        try:
            await handle_client(reader, writer, cfg)
        finally:
            if task is not None:
                clients.discard(task)

    server = await asyncio.start_server(
        serve_client, host, port, limit=MAX_HEAD
    )
    log.info(
        "proxygw escuchando en %s:%s -> %s:%s (usuario %s)",
        host,
        port,
        cfg["PROXY_HOST"],
        cfg["PROXY_PORT"],
        cfg["PROXY_USER"],
    )
    stop = asyncio.get_running_loop().create_future()
    for sig in (signal.SIGINT, signal.SIGTERM):
        asyncio.get_running_loop().add_signal_handler(sig, stop.set_result, None)
    await stop
    # En Python 3.12, wait_closed() espera a que terminen TODAS las conexiones
    # abiertas: con un tunel vivo, systemd acabaria matando el proceso y la
    # unidad quedaria en estado failed. Cerramos y cancelamos nosotros.
    log.info("deteniendo el gateway")
    server.close()
    pending = [t for t in clients if not t.done()]
    for task in pending:
        task.cancel()
    if pending:
        await asyncio.gather(*pending, return_exceptions=True)
    try:
        await asyncio.wait_for(server.wait_closed(), 5)
    except asyncio.TimeoutError:
        log.warning("quedaban conexiones abiertas; saliendo de todos modos")


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
```

### 9.2 `~/.local/bin/proxy-on`

- Tamano: 6800 bytes, 202 lineas, permisos 755.
- Lenguaje: bash.

```bash
#!/usr/bin/env bash
# proxy-on: arranca el gateway digest y activa el proxy en el sistema.
# Uso:   proxy-on            (pide credenciales la primera vez)
#        proxy-on --no-hook  (no toca ~/.bashrc)
# Si lo ejecutas con "source", ademas exporta las variables en esa terminal.

set -uo pipefail

CFG_DIR="$HOME/.config/proxygw"
CFG="$CFG_DIR/config"
ENVF="$CFG_DIR/env"
BIN="$HOME/.local/bin/proxygw"
SERVICE="proxygw.service"
HOOK_MARK="# >>> proxygw: variables del proxy local >>>"

say() { printf '%s\n' "$*"; }

# ---------------------------------------------------------------- configuracion
ensure_config() {
    mkdir -p "$CFG_DIR"
    chmod 700 "$CFG_DIR"

    local have=1
    if [ -f "$CFG" ] && ! grep -q 'CAMBIAME' "$CFG"; then
        # shellcheck disable=SC1090
        . "$CFG" 2>/dev/null || true
        [ -n "${PROXY_HOST:-}" ] && [ -n "${PROXY_PORT:-}" ] &&
            [ -n "${PROXY_USER:-}" ] && [ -n "${PROXY_PASS:-}" ] && have=0
    fi

    if [ "$have" -ne 0 ]; then
        say "Primera vez: necesito los datos del proxy externo."
        read -r -p "  host (ej. proxy.empresa.com): " _host
        read -r -p "  puerto [8080]: " _port
        _port="${_port:-8080}"
        read -r -p "  usuario: " _user
        read -r -s -p "  contrasena: " _pass
        say ""
        read -r -p "  puerto local del gateway [3128]: " _listen
        _listen="${_listen:-3128}"
        read -r -p "  excluir del proxy (no_proxy) [localhost,127.0.0.1,::1,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16]: " _noproxy
        _noproxy="${_noproxy:-localhost,127.0.0.1,::1,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16}"

        case "$_port$_listen" in
            *[!0-9]*) say "ERROR: los puertos deben ser numericos."; exit 1 ;;
        esac

        umask 077
        cat > "$CFG" <<EOF
# proxygw - datos del proxy externo (NO compartir este archivo)
PROXY_HOST=$_host
PROXY_PORT=$_port
PROXY_USER=$_user
PROXY_PASS=$_pass
LISTEN=127.0.0.1:$_listen
NO_PROXY=$_noproxy
EOF
        chmod 600 "$CFG"
        say "Configuracion guardada en $CFG (permisos 600)."
    fi

    . "$CFG"
    LOCAL_PORT="${LISTEN##*:}"
    NO_PROXY="${NO_PROXY:-localhost,127.0.0.1,::1}"
}

check_upstream() {
    say "Comprobando el proxy externo (esquema de autenticacion)..."
    local scheme
    scheme=$(curl -sI -m 10 -x "http://$PROXY_HOST:$PROXY_PORT" https://example.com 2>/dev/null |
        grep -i '^proxy-authenticate:' | head -n 1 |
        sed 's/^[^:]*:[[:space:]]*//' | cut -d' ' -f1)
    case "$scheme" in
        Digest*|digest*) say "  OK: el proxy pide Digest." ;;
        "") say "  Aviso: no respondio 407 (sin auth, o no se pudo conectar). Se probara igual." ;;
        *) say "  AVISO: el proxy pide '$scheme', no Digest. El gateway no podra autenticarse." ;;
    esac
}

# ----------------------------------------------------------------- gateway
start_gateway() {
    if systemctl --user daemon-reload 2>/dev/null &&
        systemctl --user restart "$SERVICE" 2>/dev/null; then
        say "Servicio $SERVICE arrancado o reiniciado (systemd de usuario)."
        return 0
    fi
    say "systemd de usuario no disponible; arrancando en segundo plano."
    if [ -f "$CFG_DIR/pid" ] && kill -0 "$(cat "$CFG_DIR/pid")" 2>/dev/null; then
        kill "$(cat "$CFG_DIR/pid")" 2>/dev/null
        rm -f "$CFG_DIR/pid"
        for _ in $(seq 1 20); do
            ss -ltn 2>/dev/null | grep -q "127.0.0.1:$LOCAL_PORT\b" || break
            sleep 0.25
        done
    fi
    nohup "$BIN" >>"$CFG_DIR/proxygw.log" 2>&1 &
    echo $! >"$CFG_DIR/pid"
    say "Gateway en segundo plano, pid $! (log en $CFG_DIR/proxygw.log)."
}

wait_port() {
    local i
    for i in $(seq 1 40); do
        if ss -ltn 2>/dev/null | grep -q "127.0.0.1:$LOCAL_PORT\b"; then
            return 0
        fi
        sleep 0.25
    done
    return 1
}

# ----------------------------------------------------------------- entorno
write_env() {
    cat > "$ENVF" <<EOF
export http_proxy="http://127.0.0.1:$LOCAL_PORT"
export https_proxy="\$http_proxy"
export ftp_proxy="\$http_proxy"
export HTTP_PROXY="\$http_proxy"
export HTTPS_PROXY="\$http_proxy"
export no_proxy="$NO_PROXY"
export NO_PROXY="$NO_PROXY"
EOF
    chmod 644 "$ENVF"
}

apply_gnome() {
    command -v gsettings >/dev/null 2>&1 || return 0
    local schema=org.gnome.system.proxy
    gsettings set "$schema" mode 'manual' 2>/dev/null || return 0
    gsettings set "$schema.http" host '127.0.0.1'
    gsettings set "$schema.http" port "$LOCAL_PORT"
    gsettings set "$schema.https" host '127.0.0.1'
    gsettings set "$schema.https" port "$LOCAL_PORT"
    local list
    list=$(printf "'%s', " $NO_PROXY | sed 's/, $//')
    gsettings set "$schema" ignore-hosts "[$list]"
    say "Proxy del escritorio (GNOME) apuntando a 127.0.0.1:$LOCAL_PORT."
}

install_hook() {
    local rc="$HOME/.bashrc"
    [ -f "$rc" ] || touch "$rc"
    if grep -qF "$HOOK_MARK" "$rc"; then
        return 0
    fi
    cat >> "$rc" <<EOF

$HOOK_MARK
[ -f "$ENVF" ] && . "$ENVF"
# <<< proxygw <<<
EOF
    say "Hook anadido a ~/.bashrc (las terminales nuevas toman el proxy solas)."
}

# ------------------------------------------------------------------- main
ensure_config
check_upstream
start_gateway

if wait_port; then
    say "Gateway escuchando en 127.0.0.1:$LOCAL_PORT."
else
    say "ERROR: el gateway no abrio el puerto $LOCAL_PORT."
    say "--- ultimas lineas del servicio ---"
    journalctl --user -u "$SERVICE" -n 15 --no-pager 2>/dev/null ||
        tail -n 15 "$CFG_DIR/proxygw.log" 2>/dev/null
    # no dejar el servicio en bucle de reinicio
    systemctl --user stop "$SERVICE" 2>/dev/null
    if [ -f "$CFG_DIR/pid" ]; then
        kill "$(cat "$CFG_DIR/pid")" 2>/dev/null
        rm -f "$CFG_DIR/pid"
    fi
    exit 1
fi

write_env
apply_gnome
[ "${1:-}" = "--no-hook" ] || install_hook

say ""
say "Prueba de extremo a extremo:"
code=$(curl -s -o /dev/null -w '%{http_code}' -m 20 -x "http://127.0.0.1:$LOCAL_PORT" https://example.com 2>/dev/null)
[ -n "$code" ] || code=000
say "  https://example.com via gateway -> HTTP $code"
case "$code" in
    2*|3*) say "  OK: el gateway autentica con Digest y sale a Internet." ;;
    407) say "  AVISO: el proxy rechaza las credenciales (407). Revisa usuario/contrasena." ;;
    000) say "  AVISO: no hubo conexion. Revisa la red: journalctl --user -u $SERVICE -n 30" ;;
    *) say "  AVISO: codigo inesperado. Revisa: journalctl --user -u $SERVICE -n 30" ;;
esac

say ""
say "PROXY ACTIVADO."
say "  Terminales nuevas: ya lo tienen."
say "  Esta terminal: ejecuta  source ~/.config/proxygw/env"
say "  Para desactivar: proxy-off (el gateway sigue vivo para apt)"
say "  Para pararlo todo: proxy-off --todo"

if [ "${BASH_SOURCE[0]}" != "${0}" ]; then
    . "$ENVF"
    say "(Variables exportadas en esta terminal.)"
fi
```

### 9.3 `~/.local/bin/proxy-off`

- Tamano: 3564 bytes, 110 lineas, permisos 755.
- Lenguaje: bash.

```bash
#!/usr/bin/env bash
# proxy-off: desactiva el proxy en el sistema (GNOME y terminales nuevas).
# Por defecto DEJA el gateway local en marcha, inactivo, para que apt siga
# funcionando: apt solo sabe Basic y el proxy externo exige Digest.
# Uso:
#   proxy-off           desactiva el proxy del sistema; el gateway sigue
#   proxy-off --todo    ademas para el gateway (apt ya no podra actualizar)
# Si lo ejecutas con "source", ademas limpia las variables en esa terminal.

set -uo pipefail

CFG_DIR="$HOME/.config/proxygw"
CFG="$CFG_DIR/config"
ENVF="$CFG_DIR/env"
SERVICE="proxygw.service"

TODO=0
for arg in "$@"; do
    case "$arg" in
        --todo|--gateway) TODO=1 ;;
        -h|--help)
            echo "Uso: proxy-off [--todo]"
            echo "  Sin opciones: desactiva GNOME y el entorno; el gateway sigue"
            echo "                para que apt pueda actualizar."
            echo "  --todo:       para tambien el gateway (apt ya no podra"
            echo "                actualizar en esta red)."
            exit 0
            ;;
        *)
            echo "Opcion desconocida: $arg" >&2
            echo "Uso: proxy-off [--todo]" >&2
            exit 2
            ;;
    esac
done

say() { printf '%s\n' "$*"; }

say "Desactivando el proxy del sistema..."

# Sin proxy en el escritorio.
if command -v gsettings >/dev/null 2>&1; then
    gsettings set org.gnome.system.proxy mode 'none' 2>/dev/null &&
        say "Proxy del escritorio (GNOME) desactivado."
fi

# Las terminales nuevas dejan de tomarlo.
rm -f "$ENVF"

# Puerto configurado (para mensajes y comprobacion).
LOCAL_PORT=3128
if [ -f "$CFG" ]; then
    . "$CFG"
    LOCAL_PORT="${LISTEN##*:}"
fi

if [ "$TODO" -eq 1 ]; then
    say "Parando el gateway..."
    systemctl --user stop "$SERVICE" 2>/dev/null &&
        say "Servicio $SERVICE detenido." ||
        say "El servicio no estaba activo."
    # Si un stop anterior agoto el tiempo y quedo en failed, limpiarlo.
    systemctl --user reset-failed "$SERVICE" 2>/dev/null || true

    # Por si arranco en modo segundo plano (sin systemd).
    if [ -f "$CFG_DIR/pid" ]; then
        pid=$(cat "$CFG_DIR/pid")
        if kill -0 "$pid" 2>/dev/null; then
            kill "$pid" 2>/dev/null && say "Proceso $pid terminado."
        fi
        rm -f "$CFG_DIR/pid"
    fi

    for _ in $(seq 1 20); do
        ss -ltn 2>/dev/null | grep -q "127.0.0.1:$LOCAL_PORT\b" || break
        sleep 0.25
    done
    if ss -ltn 2>/dev/null | grep -q "127.0.0.1:$LOCAL_PORT\b"; then
        say "AVISO: el puerto $LOCAL_PORT sigue ocupado."
    else
        say "Puerto $LOCAL_PORT libre."
    fi
fi

say ""
say "PROXY DEL SISTEMA DESACTIVADO."
say "  Terminales nuevas: sin proxy."
say "  Esta terminal:  unset http_proxy https_proxy ftp_proxy HTTP_PROXY HTTPS_PROXY no_proxy NO_PROXY"
say "                  (o ejecuta  source ~/.local/bin/proxy-off )"

if [ "$TODO" -eq 0 ]; then
    say ""
    if ss -ltn 2>/dev/null | grep -q "127.0.0.1:$LOCAL_PORT\b"; then
        say "El gateway SIGUE ACTIVO en 127.0.0.1:$LOCAL_PORT, sin uso salvo que"
        say "algo lo llame. apt lo necesita para actualizar en esta red."
        say "Para pararlo tambien:  proxy-off --todo"
    else
        say "El gateway no estaba en marcha."
    fi
fi

if [ "$TODO" -eq 1 ]; then
    say ""
    say "Gateway parado: apt no podra actualizar en esta red hasta  proxy-on."
fi

if [ "${BASH_SOURCE[0]}" != "${0}" ]; then
    unset http_proxy https_proxy ftp_proxy HTTP_PROXY HTTPS_PROXY no_proxy NO_PROXY
    say "(Variables borradas en esta terminal.)"
fi
```

### 9.4 `~/.config/systemd/user/proxygw.service`

- Tamano: 326 bytes, 14 lineas, permisos 644.
- Lenguaje: ini (unidad systemd).

```ini
[Unit]
Description=Gateway local con autenticacion DIGEST (127.0.0.1:3128)
Documentation=https://github.com/melianjk/proxy-digest/blob/main/docs/opciones-proxy-digest.md
After=network-online.target

[Service]
Type=simple
ExecStart=%h/.local/bin/proxygw
Restart=on-failure
RestartSec=3
TimeoutStopSec=10

[Install]
WantedBy=default.target
```

### 9.5 `/usr/local/bin/apt-proxy-auto`

- Tamano: 1273 bytes, 38 lineas, permisos 755, propietario `root:root`.
- Lenguaje: `sh` (POSIX).

```sh
#!/bin/sh
# apt-proxy-auto - le dice a apt si hay que usar el gateway local.
#
# apt lo llama una vez por URI (Acquire::{http,https}::Proxy-Auto-Detect).
#
# IMPORTANTE: apt ejecuta esto con privilegios reducidos (usuario _apt) cuando
# corre como root, asi que este archivo debe vivir en una ruta que _apt pueda
# atravesar, como /usr/local/bin. No leer nada de /home: _apt no llega ahi.
#
#   puerto abierto  -> imprime http://<host:puerto>  y apt pasa por el proxy
#   puerto cerrado  -> no imprime nada               y apt va directo
#
# Sale siempre con 0 para no romper apt si algo falla.

LISTEN=127.0.0.1:3128
HOST=${LISTEN%:*}
PORT=${LISTEN##*:}

if timeout 2 bash -c "exec 3<>/dev/tcp/$HOST/$PORT" 2>/dev/null; then
    decision=proxy
    printf 'http://%s:%s\n' "$HOST" "$PORT"
else
    decision=direct
fi

# Rastro para diagnostico: quien lo ejecuto y que decidio. Se corta a 200
# lineas para que no crezca sin fin; si no se puede escribir, se ignora.
LOG=/tmp/apt-proxy-auto.log
lines=0
[ -r "$LOG" ] && lines=$(wc -l < "$LOG" 2>/dev/null)
[ -n "$lines" ] || lines=0
if [ "$lines" -lt 200 ]; then
    { printf '%s uid=%s orig=%s -> %s\n' \
        "$(date '+%Y-%m-%d %H:%M:%S')" "$(id -u)" "${1##*/}" "$decision" \
        >> "$LOG"; } 2>/dev/null
fi

exit 0
```

### 9.6 `/etc/apt/apt.conf.d/95proxy-auto.conf`

- Tamano: 385 bytes, 6 lineas, permisos 644, propietario `root:root`.
- Lenguaje: configuracion de apt.

```text
// apt usa el gateway local solo mientras este escuchando.
// Lo decide /usr/local/bin/apt-proxy-auto, que apt ejecuta en cada conexion.
// Debe vivir en /usr/local/bin: apt corre el script como usuario _apt y _apt
// no puede atravesar /home/melian.
Acquire::http::Proxy-Auto-Detect  "/usr/local/bin/apt-proxy-auto";
Acquire::https::Proxy-Auto-Detect "/usr/local/bin/apt-proxy-auto";
```

### 9.7 `proxygw-setup.sh`

- Tamano: 11095 bytes, 340 lineas, permisos 755.
- Lenguaje: bash.
- Vive en la carpeta del kit, no en `~/.local/bin`.

```bash
#!/usr/bin/env bash
# proxygw-setup.sh: instala o desinstala proxygw y su integracion con apt.
#
# Uso:
#   ./proxygw-setup.sh instalar     [--sin-apt] [--simular]
#   ./proxygw-setup.sh desinstalar  [--sin-apt] [--simular] [--si]
#                                   [--borrar-credenciales]
#   ./proxygw-setup.sh estado
#
# "instalar" copia los archivos de esta carpeta a ~/.local/bin y
# ~/.config/systemd/user, y con sudo a /usr/local/bin y /etc/apt/apt.conf.d.
# No arranca el gateway: despues hay que ejecutar "proxy-on", que pide las
# credenciales la primera vez.
#
# "desinstalar" hace lo mismo que la seccion 7 del manual. Pide confirmacion
# antes de borrar; "--si" no pregunta y, en ese caso, la contrasena se
# conserva salvo que se indique "--borrar-credenciales".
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
for arg in "$@"; do
    case "$arg" in
        --simular)             SIMULAR=1 ;;
        --sin-apt)             SIN_APT=1 ;;
        --si)                  SI=1 ;;
        --borrar-credenciales) BORRAR_CRED=1 ;;
        *) echo "Opcion desconocida: $arg" >&2; exit 2 ;;
    esac
done

APT_SCRIPT=/usr/local/bin/apt-proxy-auto
APT_CONF=/etc/apt/apt.conf.d/95proxy-auto.conf
APT_VIEJO=/etc/apt/apt.conf.d/95proxy-auto
LOG=/tmp/apt-proxy-auto.log
CFG_DIR="$HOME/.config/proxygw"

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
    for f in proxygw proxy-on proxy-off proxygw.service; do
        [ -f "$DIR/$f" ] || { aviso "falta $DIR/$f"; faltan=1; }
    done
    if [ "$SIN_APT" -eq 0 ]; then
        for f in apt-proxy-auto 95proxy-auto.conf; do
            [ -f "$DIR/$f" ] || { aviso "falta $DIR/$f"; faltan=1; }
        done
    fi
    return "$faltan"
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

    paso "1/3 Scripts del usuario"
    run install -d "$HOME/.local/bin" "$HOME/.config/systemd/user"
    run install -m 755 "$DIR/proxygw"  "$HOME/.local/bin/proxygw"
    run install -m 755 "$DIR/proxy-on" "$HOME/.local/bin/proxy-on"
    run install -m 755 "$DIR/proxy-off" "$HOME/.local/bin/proxy-off"
    run install -m 644 "$DIR/proxygw.service" \
        "$HOME/.config/systemd/user/proxygw.service"
    run systemctl --user daemon-reload

    paso "2/3 Integracion con apt (pide sudo)"
    if [ "$SIN_APT" -eq 1 ]; then
        dato "omitida por --sin-apt"
    else
        run_root install -m 755 -o root -g root "$DIR/apt-proxy-auto" "$APT_SCRIPT"
        run_root install -m 644 -o root -g root "$DIR/95proxy-auto.conf" "$APT_CONF"
        if [ -e "$APT_VIEJO" ]; then
            run_root rm -f "$APT_VIEJO"
        fi
    fi

    paso "3/3 Comprobacion"
    if [ "$SIMULAR" -eq 1 ]; then
        dato "simulacion terminada; no se comprueba nada"
        return 0
    fi
    local problemas=0
    for f in "$HOME/.local/bin/proxygw" "$HOME/.local/bin/proxy-on" \
             "$HOME/.local/bin/proxy-off" \
             "$HOME/.config/systemd/user/proxygw.service"; do
        if [ -x "$f" ] || [ -e "$f" ]; then
            dato "ok  $f"
        else
            aviso "no quedo $f"; problemas=1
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
    if systemctl --user is-active --quiet proxygw.service 2>/dev/null; then
        dato "proxy-on (reinicia el gateway) para usar la version recien"
        dato "instalada"
    fi
    return 0
}

desinstalar() {
    paso "Aviso"
    dato "Se quitaran: scripts, unidad systemd, hook de ~/.bashrc, entorno,"
    dato "integracion con apt y el log de diagnostico."
    dato "La contrasena se conserva salvo que uses --borrar-credenciales."
    if [ "$SIMULAR" -eq 0 ] && ! confirmar "Continuar"; then
        dato "Cancelado."
        return 1
    fi

    paso "1/7 Parar el gateway"
    if command -v proxy-off >/dev/null 2>&1; then
        run proxy-off --todo
    else
        run systemctl --user stop proxygw.service
        run systemctl --user disable proxygw.service
        if command -v gsettings >/dev/null 2>&1; then
            run gsettings set org.gnome.system.proxy mode 'none'
        fi
    fi

    paso "2/7 Hook de ~/.bashrc"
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

    paso "3/7 Unidad systemd"
    run systemctl --user stop proxygw.service 2>/dev/null
    run systemctl --user disable proxygw.service 2>/dev/null
    run rm -f "$HOME/.config/systemd/user/proxygw.service"
    run systemctl --user daemon-reload

    paso "4/7 Ejecutables"
    run rm -f "$HOME/.local/bin/proxygw" \
             "$HOME/.local/bin/proxy-on" \
             "$HOME/.local/bin/proxy-off"

    paso "5/7 Datos"
    run rm -f "$CFG_DIR/env" "$CFG_DIR/pid" "$CFG_DIR/proxygw.log"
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

    paso "6/7 Integracion con apt (pide sudo)"
    if [ "$SIN_APT" -eq 1 ]; then
        dato "omitida por --sin-apt"
    elif [ -e "$APT_SCRIPT" ] || [ -e "$APT_CONF" ] || [ -e "$LOG" ]; then
        run_root rm -f "$APT_SCRIPT" "$APT_CONF" "$APT_VIEJO"
        run_root rm -f "$LOG"
    else
        dato "no estaba instalada"
    fi

    paso "7/7 Comprobacion"
    if [ "$SIMULAR" -eq 1 ]; then
        dato "simulacion terminada; no se comprueba nada"
        return 0
    fi
    local problemas=0 f
    for f in "$HOME/.local/bin/proxygw" "$HOME/.local/bin/proxy-on" \
             "$HOME/.local/bin/proxy-off" \
             "$HOME/.config/systemd/user/proxygw.service"; do
        if [ -e "$f" ]; then aviso "sigue existiendo $f"; problemas=1; fi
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
        exit 2
        ;;
esac
```

---

## 10. Diagnostico

### 10.1 La prueba final de `proxy-on` no da 200

| Codigo | Causa probable | Que hacer |
|---|---|---|
| `407` | El proxy rechaza las credenciales: usuario o contrasena incorrectos, o el proxy espera un dominio (`usuario@dominio`) | Edita `~/.config/proxygw/config` y vuelve a activar |
| `000` | No hubo conexion | `systemctl --user status proxygw.service`; `journalctl --user -u proxygw.service -n 30`; `ss -ltn \| grep 3128` |
| `502` | El gateway no pudo completar: mira el motivo en el cuerpo (`el proxy pide basic, no digest`, `el proxy respondio XXX`) | Revisa el mensaje y el log |
| Otro | El proxy responde algo inesperado | Revisa `journalctl` |

### 10.2 Mensajes del gateway y que significan

| Mensaje | Significado |
|---|---|
| `el proxy pide basic, no digest` | El servidor no usa Digest. Este gateway no sirve para ese caso: habria que usar Basic directamente |
| `falta el archivo de configuracion` | No se ha ejecutado `proxy-on` nunca, o se borro `~/.config/proxygw/config` |
| `faltan PROXY_PASS en ...` | Config incompleta o con espacios raros |
| `address already in use` | Otro proceso ocupa el 3128 (por ejemplo Squid, que escucha justo en `*:3128`) |
| `timeout esperando datos` | El cliente abrio la conexion y no envio nada; inofensivo (sondeos de puerto) |

### 10.3 Comandos de comprobacion, en orden de utilidad

```bash
journalctl --user -u proxygw.service -n 40 --no-pager
curl -sI -x http://127.0.0.1:3128 https://example.com | head -3
curl -sI -x http://127.0.0.1:3128 http://example.com   | head -3
curl -sI -x http://PROXY:PUERTO https://example.com | grep -i proxy-authenticate
systemctl --user status proxygw.service
ss -ltnp | grep 3128
gsettings get org.gnome.system.proxy mode
echo "$http_proxy" ; echo "$no_proxy"
sed -n '/proxygw/,+2p' ~/.bashrc
```

### 10.4 Probar las credenciales sin pasar por el gateway

curl sabe hacer Digest el mismo. Si esto funciona y el gateway no, el fallo
esta en la configuracion del gateway; si tampoco funciona, el problema es de
red o de credenciales:

```bash
curl -sI --proxy-digest -U 'usuario:contrasena' \
     -x http://PROXY:PUERTO https://example.com
```

Con `--proxy-anyauth` curl elige el esquema solo:

```bash
curl -sI --proxy-anyauth -U 'usuario:contrasena' \
     -x http://PROXY:PUERTO https://example.com
```

### 10.5 `proxy-on: command not found`

```bash
case ":$PATH:" in *":$HOME/.local/bin:"*) echo "PATH ok";; *) echo "falta";; esac
hash -r                      # tras instalar o mover los scripts
ls -l ~/.local/bin/proxy-on  # debe existir y ser ejecutable (755)
```

### 10.6 El proxy funciona en la terminal pero no en el navegador o en apt

- **Navegador o apps del menu**: no leen las variables de shell, leen la
  configuracion de GNOME. Comprueba
  `gsettings get org.gnome.system.proxy mode` y que host/puerto sean
  `127.0.0.1` y el puerto de `LISTEN`.
- **apt**: ya esta resuelto con `Proxy-Auto-Detect` (seccion 6.6). Si falla,
  mira [10.9](#109-apt-casos-concretos).
- **docker**: configuracion propia (`~/.docker/config.json` o el daemon), no
  basta la variable de entorno.
- **git**: si tiene proxy fijado con `git config --global http.proxy`, ese
  valor gana sobre la variable; revisalo con
  `git config --global --get http.proxy`.

### 10.7 El servicio entra en bucle de reinicio

La unidad tiene `Restart=on-failure`. Si la configuracion esta mal, el proceso
falla y systemd lo relanza cada 3 s. `proxy-on` ya hace
`systemctl --user stop` y muestra las ultimas lineas del log cuando el puerto
no abre, precisamente para evitar ese bucle. Si te pasa a mano:

```bash
systemctl --user stop proxygw.service
~/.local/bin/proxygw            # en primer plano: el error sale por pantalla
journalctl --user -u proxygw.service -n 20
```

La parada es rapida aunque haya conexiones abiertas: `proxygw` cancela sus
tareas y cierra el servidor, y la unidad tiene `TimeoutStopSec=10` como red de
seguridad. Si un `systemctl --user stop` se alarga y la unidad queda en
`failed` con `Result=timeout`, mira el journal; con la version actual no
deberia ocurrir (se corrigio la espera de `wait_closed()` de Python 3.12, que
aguantaba los tuneles abiertos hasta que systemd mataba el proceso).

### 10.8 Si el proxy externo empieza a pedir otro esquema

Si el reto deja de ser `Digest` y pasa a `Basic`, `NTLM` o `Negotiate`, el
gateway no sirve: devuelve `502` con el motivo. Comprueba el reto con:

```bash
curl -sI -x http://PROXY:PUERTO https://example.com | grep -i proxy-authenticate
```

### 10.9 apt: casos concretos

Orden de comprobacion:

```bash
apt-config dump | grep -i Auto-Detect
ls -l /usr/local/bin/apt-proxy-auto
sudo apt update
tail -5 /tmp/apt-proxy-auto.log
sudo apt-get -o Debug::Acquire::http=true update 2>&1 | grep -i 'auto proxy detect'
```

| Sintoma | Causa | Solucion |
|---|---|---|
| No hay log y `sudo apt update` funciona | apt no llamo al script: el drop-in no se lee o no existe | `ls -l /etc/apt/apt.conf.d/95proxy-auto.conf`; comprueba que termina en `.conf`; reinstala con el kit |
| No hay log y apt falla | Igual que arriba, o apt no soporta la directiva | Mira el debug: debe salir `Using auto proxy detect command` |
| `cannot create /tmp/apt-proxy-auto.log: Permission denied` | `fs.protected_regular`: el log lo creo otro usuario | No lo crees a mano; borralo con `sudo rm -f /tmp/apt-proxy-auto.log` y deja que `_apt` lo cree |
| El log dice `uid=1000` | El script corrio como tu usuario (apt sin sudo) | Es normal en `apt-get download`; para la prueba real usa `sudo apt update` |
| El log dice `uid=42 ... -> direct` con el gateway encendido | El puerto no estaba escuchando en ese instante | `ss -ltn \| grep 3128`; `systemctl --user status proxygw`; `proxy-on` |
| `-> proxy` pero apt falla con 407/502 | El gateway no autentica contra el proxy externo | `proxy-on` debe dar 200; revisa credenciales (10.1) |
| `-> direct` y apt falla con timeout/404 | El gateway no esta escuchando (tras `proxy-off --todo`) y la salida directa esta interceptada | Enciende el gateway con `proxy-on`; con `proxy-off` normal el gateway sigue vivo |

---

## 11. Limitaciones conocidas

- Solo Digest: no Basic, NTLM ni Kerberos/Negotiate, y no `qop=auth-int` (que
  exige hashear el cuerpo de la peticion).
- Cuerpo de peticion con `Transfer-Encoding: chunked` no se soporta; con
  `Content-Length` si. En la practica afecta a subidas muy concretas.
- No hay keep-alive hacia el proxy padre: una conexion por peticion. Para
  navegacion normal es suficiente; con muchas peticiones seguidas se nota en
  latencia, no en funcionalidad.
- No cachea nada: es un gateway, no un proxy de cache.
- No inspecciona TLS: el tunel CONNECT es opaco. Por eso no puede aplicar
  reglas por URL dentro de HTTPS, solo por host.
- No es un proxy para toda la red: escucha en `127.0.0.1`.
- Un solo proxy padre; no hay conmutacion por fallo ni balanceo.
- La contrasena se guarda en claro (permisos 600) porque Digest la necesita en
  claro para calcular el hash. No hay forma de evitarlo sin un almacen de
  secretos ni un agente de autenticacion.
- No hay interfaz grafica ni bandeja de sistema: todo es linea de comandos.
- Pensado para un usuario en un escritorio, no para varios usuarios ni para un
  servidor compartido.
- Con `proxy-off` el gateway sigue vivo a proposito, para que apt actualice;
  solo `proxy-off --todo` lo para. En esta red, sin gateway, apt no puede
  actualizar (la salida directa esta interceptada); no es un fallo del script.
- La integracion con apt es especifica de Debian/Ubuntu (`_apt`,
  `apt.conf.d`); en otras distribuciones hay que configurar el gestor a mano.

---

## 12. Anexo: comprobaciones manuales

### 12.1 Que el gateway responde (sin salir a Internet)

```bash
nc -z 127.0.0.1 3128 && echo "puerto abierto"
```

### 12.2 Peticion HTTPS a traves del gateway

```bash
curl -v -x http://127.0.0.1:3128 https://example.com -o /dev/null
# en el log debe aparecer: "CONNECT example.com:443 407 -> reintento con
# digest" y despues "CONNECT example.com:443 200"
```

### 12.3 Peticion HTTP plana (URI absoluta)

```bash
curl -v -x http://127.0.0.1:3128 http://example.com -o /dev/null
# en el log: "GET http://example.com/ 407 -> reintento con digest" y luego
# "GET http://example.com/ 200"
```

### 12.4 Verificar el calculo Digest contra el vector del RFC 2617

Con la configuracion del RFC (usuario Mufasa, realm `testrealm@host.com`,
contrasena `Circle Of Life`, metodo GET, uri `/dir/index.html`, nonce
`dcd98b7102dd2f0e8b11d0f600bfb0c093`, cnonce `0a4f113b`, nc `00000001`) el
resultado debe ser:

```text
response = 6629fae49393a05397450978507c4ef1
```

Se comprueba importando el gateway y llamando a `build_digest` con esos
valores; `response=` en la cabecera devuelta debe coincidir. Esta prueba se
ejecuto durante el desarrollo y paso.

### 12.5 Ciclo completo

```bash
proxy-on                  # debe terminar con HTTP 200
curl -sI -x http://127.0.0.1:3128 https://example.com | head -1
journalctl --user -u proxygw.service -n 10 --no-pager
proxy-off
ss -ltn | grep 3128       # SIGUE a la escucha: es lo que necesita apt
gsettings get org.gnome.system.proxy mode   # 'none'
proxy-off --todo
ss -ltn | grep 3128       # ahora sin resultados
```

### 12.6 Comprobaciones de apt

```bash
apt-config dump | grep -i Auto-Detect
/usr/local/bin/apt-proxy-auto http://archive.ubuntu.com/ubuntu/dists/noble/InRelease
sudo apt update
tail -3 /tmp/apt-proxy-auto.log
```

La segunda orden debe imprimir `http://127.0.0.1:3128` si el gateway esta
encendido, y nada si esta apagado (`echo $?` debe dar 0 en ambos casos).

### 12.7 Ciclo completo del kit (instalar / desinstalar)

```bash
cd ~/Escritorio/proxy-digest
./proxygw-setup.sh estado
./proxygw-setup.sh desinstalar --simular     # solo muestra
./proxygw-setup.sh instalar                  # reinstala
proxy-on
```

La desinstalacion real, sin `--simular`, quita todo y conserva la contrasena.
Se probo el ciclo completo: desinstalar, comprobar que no quedaba nada y
reinstalar.

---

## 13. Registro de cambios

| Fecha | Cambio |
|---|---|
| 30 nov 2026 | Gateway `proxygw`, `proxy-on`, `proxy-off` y unidad systemd. Pruebas: vector RFC 2617, proxy falso con Digest, ciclo real con GNOME. |
| 1 dic 2026 | Integracion con apt mediante `Proxy-Auto-Detect` (`apt-proxy-auto` + `95proxy-auto.conf`). Verificado con `sudo apt update` como `_apt` (uid 42) y con el gateway apagado (decision `direct`). |
| 1 dic 2026 | Kit instalable en `~/Escritorio/proxy-digest` y `proxygw-setup.sh` (instalar / desinstalar / estado, con `--simular`, `--sin-apt`, `--si`, `--borrar-credenciales`). Ciclo real desinstalar/reinstalar probado. |
| 1 dic 2026 | Este manual, reescrito en Markdown, con inventario, fuentes completas, desinstalacion manual y automatica, y diagnostico de apt. |
| 3 dic 2026 | Interfaz grafica `proxygw-gui` (PyQt6) sobre el mismo kit: estado, activar/desactivar, ajustes y registro. Se instala con `instalar` (y `--con-venv` para el entorno virtual); el CLI queda igual. |
| 1 dic 2026 | `proxy-off` separa apagar el proxy del sistema (deja el gateway para apt) de pararlo todo (`--todo`). Corregida la parada: `wait_closed()` de Python 3.12 esperaba los tuneles abiertos y systemd mataba el proceso a los 90 s; ahora cancela las conexiones y para en menos de 1 s. |

---

*Fin del documento.*
