# Opcion A vs Opcion B - Usar un proxy externo con autenticacion Digest

| Dato | Valor |
|---|---|
| Equipo | Ubuntu 24.04, usuario `melian` |
| Fecha | 2026-11-30 (documento de decision) |
| Estado | Historico: la opcion B se implemento el 30 de noviembre y la integracion con apt el 1 de diciembre. Ver `manual-proxygw.md` |
| Objeto | Comparar las dos formas de atravesar un proxy que exige Digest y justificar la elegida |

> Documento sin tildes a proposito, para poder copiarlo a una terminal o a un
> archivo de configuracion sin problemas de codificacion.

---

## Indice

1. [Contexto rapido](#1-contexto-rapido)
2. [Opcion A: cada aplicacion habla directo con el proxy](#2-opcion-a-cada-aplicacion-habla-directo-con-el-proxy)
3. [Opcion B: gateway local en 127.0.0.1:3128](#3-opcion-b-gateway-local-en-1270013128)
4. [Comparacion rapida](#4-comparacion-rapida)
5. [Recomendacion](#5-recomendacion)
6. [Resultado final](#6-resultado-final)
7. [Datos que hacen falta para construir la opcion B](#7-datos-que-hacen-falta-para-construir-la-opcion-b)

---

## 1. Contexto rapido

Tu red exige salir a Internet a traves de un proxy externo que pide
autenticacion HTTP de tipo **Digest** (no Basic). Digest no manda la
contrasena: manda un hash calculado con un "reto" (nonce) que el proxy envia.
Ese detalle es el que rompe casi todo, porque la mayoria de programas solo
saben hacer Basic.

Squid queda descartado como intermediario: en `cache_peer` solo acepta
`login=user:pass` (Basic), `login=PASS`/`login=PASSTHRU` (el propio Squid dice
"only Basic auth will work through a proxy") y `login=NEGOTIATE`. No existe
forma de decirle a Squid "negocia Digest contra el padre".

Hay entonces dos caminos. Se pueden combinar, pero conviene entender cada uno
por separado.

---

## 2. Opcion A: cada aplicacion habla directo con el proxy

### 2.1 Que es

No instalas nada en medio. Cada programa que necesita salir a Internet se
configura para usar el proxy externo, y ese programa (o su libreria) hace el
handshake Digest por su cuenta. No hay servicio local, no hay puerto ocupado,
no hay demonio que mantener.

```text
        [ curl / git / Firefox / python ]  --DIGEST-->  [ PROXY externo ] --> Internet
```

Cada aplicacion negocia su propio `407` -> respuesta Digest -> conexion.

### 2.2 Donde funciona bien

- **curl**: soporta Digest de primera mano.

  ```bash
  curl --proxy http://PROXY:PUERTO --proxy-digest -U usuario:pass https://example.com
  curl --proxy http://PROXY:PUERTO --proxy-anyauth -U usuario:pass https://example.com
  ```

  `--proxy-anyauth` deja que curl elija entre Basic/NTLM/Digest solo. Tambien
  acepta la forma `curl -x http://usuario:pass@PROXY:PUERTO ...`.

- **wget**: usa `--proxy-user` / `--proxy-password`; soporta Digest si el
  proxy lo pide.

  ```bash
  wget -e use_proxy=yes -e http_proxy=http://PROXY:PUERTO \
       --proxy-user=usuario --proxy-password=pass URL
  ```

- **Python con requests**: existe la clase `HTTPProxyDigestAuth` de
  `requests-toolbelt`. **Ojo**: solo funciona con destinos `http://`; con
  `https://` falla con 407 porque el Digest tiene que ir en el CONNECT y la
  clase no lo hace (issues 136 y 321 de `requests-toolbelt`, abiertos). Para
  HTTPS hay que copiar una subclase que sobrescribe `handle_407` y
  `build_digest_header` con `method="CONNECT"`. Ese modulo
  (`requests_digest_proxy`) **no esta en PyPI**: es un gist que se pega en el
  proyecto.

- **Navegadores**: Firefox, Chrome/Chromium y Edge muestran el dialogo de
  usuario/contrasena cuando el proxy responde 407 con Digest, y lo resuelven
  bien. Es el caso mas comodo de la opcion A.

  ```text
  Firefox: Ajustes > Red > Configuracion de conexion > Manual
           (o about:config: network.proxy.type=1, network.proxy.http,
            network.proxy.http_port, network.proxy.ssl, network.proxy.ssl_port)
  Chrome/Chromium: usa la configuracion del sistema (GNOME) o
           --proxy-server="http://PROXY:PUERTO" y pedira credenciales.
  ```

  En escritorios que no son GNOME (XFCE, por ejemplo), Chrome/Chromium no
  leen `org.gnome.system.proxy` y salen directo. El instalador crea
  lanzadores de usuario en `~/.local/share/applications` que arrancan el
  navegador con `XDG_CURRENT_DESKTOP=GNOME`, para que usen el mismo
  interruptor que Firefox: `proxy-on` los activa y `proxy-off` los
  desactiva. Solo se generan para navegadores Chromium ya instalados; si
  instalas uno despues, vuelve a ejecutar `./proxygw-setup.sh instalar`.

### 2.3 Donde no funciona o da problemas

- **apt / apt-get**: solo manda Basic desde `Acquire::http::Proxy`. Con Digest
  veras `407 Proxy Authentication Required` y el error
  "El metodo HTTP 407 no admite el tipo de peticion". No hay opcion nativa
  para Digest en apt.
- **npm / yarn / pnpm**: `proxy` + `proxy-auth` en `.npmrc` son Basic.
- **pip**: `--proxy user:pass@host` solo hace Basic.
- **git sobre https**: `http.proxy` con usuario:pass en la URL es Basic.
- **Docker daemon**: `HTTP_PROXY`/`HTTPS_PROXY` con credenciales en la URL es
  Basic.
- **Cualquier aplicacion sin opcion de credenciales de proxy.**

Es decir: la opcion A cubre navegador y curl, y deja fuera justo las
herramientas de desarrollo (apt, npm, pip, git, docker), que es donde mas se
sufre.

### 2.4 Como activarla y desactivarla

No hay interruptor global real, porque no hay componente comun. Se hace por
aplicacion o por sesion:

- Solo la sesion de shell actual (se va al cerrar la terminal):

  ```bash
  export http_proxy="http://usuario:pass@PROXY:PUERTO"
  export https_proxy="$http_proxy"
  export no_proxy="localhost,127.0.0.1,::1"
  # desactivar:
  unset http_proxy https_proxy no_proxy
  ```

- Permanente para tu usuario: esas mismas lineas en `~/.bashrc` o
  `~/.profile`. Desactivar = comentarlas.
- Navegador: se activa y desactiva en Ajustes > Red. Es el unico
  "interruptor" comodo de esta opcion.

### 2.5 Ventajas y desventajas

**Ventajas**

- Cero software nuevo, cero servicios, cero puertos abiertos.
- Nada que se caiga ni que reiniciar.
- No hay riesgo de dejar un proxy abierto en la red.
- Funciona hoy mismo en navegador y curl.

**Desventajas**

- Las credenciales quedan en texto plano en `~/.bashrc`, en `.npmrc`, en la
  config de git, etc.
- No cubre apt, npm, pip, git, docker: cada uno fallara con 407.
- No hay un solo interruptor: hay N configuraciones que activar/desactivar.
- Algunas aplicaciones piden la contrasena cada vez (o la cachean mal).
- Si la contrasena cambia, hay que editar varios sitios.

### 2.6 Como probarla

```bash
curl -sI -x http://PROXY:PUERTO https://example.com | head -5
# Sin 407 -> el proxy te acepta; anade -U usuario:pass --proxy-digest.
# 407     -> falta autenticacion (normal en el primer intento).

curl -x http://PROXY:PUERTO -U usuario:pass --proxy-digest -I https://example.com
# 200/301 -> credenciales y Digest correctos.
```

---

## 3. Opcion B: gateway local en 127.0.0.1:3128

### 3.1 Que es

Levantas un proxy pequeno en tu propia maquina, escuchando solo en loopback.
Las aplicaciones se configuran contra `127.0.0.1:3128` sin usuario ni
contrasena (nadie mas puede llegar ahi salvo tu equipo). El gateway recibe la
peticion, habla con el proxy externo, resuelve el 407 con Digest usando tus
credenciales guardadas, y reenvia el trafico.

```text
   [ apt / npm / pip / git / Firefox / cualquier cosa ]
                        |
                        |  sin autenticacion, solo 127.0.0.1:3128
                        v
                [ GATEWAY local ]  --DIGEST-->  [ PROXY externo ] --> Internet
```

La clave: para las aplicaciones es un proxy normal y tonto. Toda la
complejidad de Digest vive en un solo sitio, y lo que saben hacer Basic lo
usan sin saber que arriba hay Digest.

### 3.2 Por que no sirve un paquete "listo"

Se revisaron los candidatos de PyPI y todos autentican contra el padre solo
con Basic (usuario:contrasena en la URL):

| Paquete | Limitacion |
|---|---|
| `proxy.py` | upstream-proxy con Basic |
| `pproxy` | remoto con user:pass, Basic |
| `proxy-relay` | convierte proxies autenticados en locales, pero por URL user:pass, Basic |
| `ssproxy` | documenta explicitamente "Basic auth support" |
| `requests-toolbelt` | `HTTPProxyDigestAuth` falla en CONNECT (HTTPS) |

Ninguno hace Digest contra el padre. Por eso el gateway se armo a mano.

### 3.3 Piezas (previstas y resultado real)

Lo previsto en este documento era un venv con `requests` +
`requests-toolbelt`. La implementacion final **no usa dependencias**: Python
3.12 con `asyncio` y la biblioteca estandar, incluyendo el calculo Digest y el
tunel CONNECT. Esto elimina el venv y el riesgo de que una libreria externa
rompa la autenticacion.

Piezas reales:

1. **Gateway**: `~/.local/bin/proxygw` (Python, stdlib). Escucha en
   `127.0.0.1:3128`, atiende peticiones `http://` directas y tuneles CONNECT
   (`https://`), y resuelve el Digest. Credenciales fuera del codigo, en
   `~/.config/proxygw/config` (600).
2. **Servicio systemd de usuario** (no root): `proxygw.service`, con
   `Restart=on-failure`. No se habilita al arranque; lo controla `proxy-on`.
3. **Interruptor**: `proxy-on` arranca el servicio, escribe
   `~/.config/proxygw/env`, configura GNOME, anade el hook de `~/.bashrc` y
   hace una prueba real. `proxy-off` desactiva GNOME y el entorno pero deja
   el gateway vivo para apt; `proxy-off --todo` lo para del todo.
4. **`no_proxy` sensato**: `localhost,127.0.0.1,::1` y los rangos privados,
   para no romper trafico interno.
5. **Integracion con apt** (anadida el 1 de diciembre):
   `Acquire::{http,https}::Proxy-Auto-Detect` con
   `/usr/local/bin/apt-proxy-auto`, para que apt use el gateway solo cuando
   esta encendido, sin variables ni `sudo -E`.

### 3.4 Que hace el gateway en cada peticion

1. Recibe `GET http://sitio/recurso` o `CONNECT sitio:443`.
2. Abre conexion al proxy externo (una por peticion; sin keep-alive).
3. Si el proxy responde 407 con `Proxy-Authenticate: Digest ...`, calcula la
   respuesta con usuario, contrasena, realm, nonce, qop y nc/cnonce.
4. Reintenta con `Proxy-Authorization: Digest ...`.
5. Para CONNECT: una vez aceptado el tunel, copia bytes en las dos direcciones
   sin mirar el contenido (el TLS sigue siendo extremo a extremo; el gateway
   **no descifra** nada).
6. Cierra y limpia.

### 3.5 Lo que hay que saber antes

- Necesitas host:puerto, usuario y contrasena del proxy externo.
- Hay que saber si pide `qop=auth` (lo normal hoy) o MD5 legacy sin qop. Se
  descubre mirando la cabecera:

  ```bash
  curl -sI -x http://PROXY:PUERTO https://example.com | grep -i proxy-authenticate
  ```

- Si el proxy usa NTLM o Kerberos en vez de Digest, este plan no aplica.
- El gateway debe escuchar **solo** en `127.0.0.1`. Si escucha en `0.0.0.0`
  quedaria como proxy abierto en tu red local sin autenticacion de entrada.
- Las credenciales van en un archivo 600 (o en el keyring); nunca en el repo,
  nunca en la linea de comandos (queda en el historial y en `ps`).
- Es codigo que tu mantienes: si el proxy cambia el esquema de autenticacion,
  hay que tocarlo.

### 3.6 Ventajas y desventajas

**Ventajas**

- Un solo interruptor: `proxy-on` / `proxy-off` (y `--todo` si quieres
  parar tambien el gateway).
- Cubre **todo**: apt, npm, pip, git, docker, navegador, curl, cualquier
  binario que respete `http_proxy`/`https_proxy`, y apt ademas por
  `Proxy-Auto-Detect`.
- Resuelve HTTPS, que es donde `requests-toolbelt` se queda corto.
- Las credenciales viven en un solo sitio, no repartidas en cinco archivos.
- El TLS no se toca: el gateway tuneliza, no descifra.

**Desventajas**

- Hay que escribir y probar codigo propio (o adaptar uno ya hecho).
- Un proceso mas que mantener, con su servicio y sus logs.
- Si el gateway se cae, se cae todo el trafico que dependa de el (salvo que
  systemd lo reinicie).
- Punto unico: si el gateway queda mal configurado y en `0.0.0.0`, es un
  agujero de seguridad.
- Consume un puerto (3128), el mismo que usaba Squid.

### 3.7 Como probarla

```bash
systemctl --user status proxygw.service          # 1) servicio arriba
curl -x http://127.0.0.1:3128 -I http://example.com   # 2) HTTP directo
curl -x http://127.0.0.1:3128 -I https://example.com  # 3) HTTPS por CONNECT
sudo apt update                                  # 4) la herramienta que fallaba
journalctl --user -u proxygw.service -n 20      # 5) 407 del padre y reintento
```

En el log del gateway debe verse el `407` del proxy padre y el reintento con
exito.

---

## 4. Comparacion rapida

| Criterio | Opcion A: apps directas | Opcion B: gateway local |
|---|---|---|
| Que es | Cada app negocia Digest | Gateway en `127.0.0.1:3128` |
| Software nuevo | Ninguno | Python (stdlib) + servicio |
| Cubre navegador | Si | Si |
| Cubre curl | Si | Si |
| Cubre apt | **No** (solo Basic) | **Si** (automatico con Proxy-Auto-Detect) |
| Cubre npm/pip | No | Si |
| Cubre git/docker | No | Si |
| Interruptor unico | No | Si (`proxy-on` / `proxy-off`) |
| HTTPS | Depende de la app | Si (tunel CONNECT) |
| Credenciales | En cada app | En un solo archivo 600 |
| Mantenimiento | Casi nulo | Codigo propio + servicio |
| Riesgo de seguridad | Minimo | Medio si se expone mal (mitigado: solo loopback) |
| Tiempo de montaje | Minutos | Una tarde |

---

## 5. Recomendacion

Si solo necesitas navegar, curl y algun script suelto: **opcion A**, hoy
mismo, sin instalar nada.

Si lo que te bloquea es apt, npm, pip o git: entonces la opcion A no te sirve
para eso (solo Basic) y necesitas la **opcion B**. El gateway no es un lujo:
es la unica forma de que herramientas que solo hablan Basic atraviesen un
proxy Digest.

Un camino intermedio razonable: empezar por la opcion A para navegador y curl
(validas credenciales y confirmas que es Digest con `qop=auth`), y solo
despues montar la opcion B con lo aprendido.

---

## 6. Resultado final

La opcion B se implemento y se probo:

- gateway en Python sin dependencias, con Digest y tunel CONNECT;
- `proxy-on` / `proxy-off` con servicio systemd de usuario, entorno y GNOME;
  `proxy-off` deja el gateway vivo para apt y `proxy-off --todo` lo para;
- integracion con apt mediante `Proxy-Auto-Detect`, verificada con
  `sudo apt update` como usuario `_apt` (uid 42) y con el gateway apagado
  (decision `direct`);
- kit instalable con `proxygw-setup.sh` (instalar / desinstalar / estado).

El detalle completo, el inventario, el codigo fuente y la desinstalacion estan
en `manual-proxygw.md`.

---

## 7. Datos que hacen falta para construir la opcion B

- host:puerto del proxy externo;
- usuario y contrasena;
- si pide `qop=auth` o MD5 legacy;
- si algo debe excluirse del proxy (intranet, localhost, rangos).

Comprobacion de versiones de las librerias que se evaluaron (ya no son
necesarias para el gateway actual):

```bash
python3 -c "import importlib.metadata as m
for p in ['requests','requests-toolbelt','proxy.py','pproxy','proxy-relay']:
    try: print(p, '=', m.version(p))
    except m.PackageNotFoundError: print(p, '= (no instalado)')"
```

---

*Fin del documento.*
