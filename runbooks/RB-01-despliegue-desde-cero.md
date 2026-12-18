# RB-01. Despliegue desde cero

| | |
|---|---|
| **Objetivo** | Dejar mini-nortelog funcionando en un equipo limpio, con las 3 URLs respondiendo |
| **Cuándo usarlo** | Primera instalación, o tras destruir el clúster o averiarse el entorno |
| **Duración** | ~3-4 min (medido: 3 min 19 s con las imágenes ya descargadas, ver prueba 7) |
| **Efecto** | Crea un clúster k3d y un namespace `mini-nortelog`; no toca nada más |

## 1. Requisitos previos

Comprueba que cada comando responde sin error:

```bash
docker info > /dev/null && echo "docker ok"
k3d version
kubectl version --client
make --version | head -1
ss -ltn | grep ':8080 ' || echo "puerto 8080 libre"
```

- Docker debe estar en marcha.
- El puerto **8080** del equipo debe estar libre.
- Si hay otros clústeres de k3d activos, páralos (`k3d cluster list`, `k3d cluster stop <nombre>`): con varios a la vez los agentes pueden no arrancar.

## 2. Procedimiento

### 2.1 Obtener el código

```bash
git clone git@github.com:Sergioromero5127/mini-nortelog-k8s.git
cd mini-nortelog-k8s
```

### 2.2 Crear el fichero de credenciales

```bash
cp .env.example .env
```

Edita `.env` y cambia `POSTGRES_PASSWORD` por una contraseña real. **No subas `.env` a Git** (ya está en `.gitignore`).

*Comprobación:* `test -f .env && echo ".env presente"`.

### 2.3 Crear el clúster

```bash
make cluster
kubectl get nodes
```

*Comprobación:* tres nodos (`server-0`, `agent-0`, `agent-1`) en estado `Ready`. Pueden tardar un minuto.

### 2.4 Importar las imágenes

```bash
make images
```

Descarga las imágenes en el Docker del equipo y las importa en el clúster. Es necesario si los nodos no pueden descargar de Docker Hub (algo habitual en WSL); si pueden, no hace daño.

### 2.5 Crear el Secret y desplegar

```bash
make secret
make deploy
```

*Comprobación:* `make deploy` termina con `condition met` para los 4 Deployments (`adminer`, `envios`, `postgres`, `web`).

### 2.6 Probar

```bash
make test
```

*Comprobación:* tres líneas `OK` (HTTP 200) para `web`, `envios` y `adminer`.

Después, abre en el navegador:

- http://web.nortelog.localhost:8080
- http://envios.nortelog.localhost:8080
- http://adminer.nortelog.localhost:8080 (servidor `postgres`; usuario y contraseña de tu `.env`)

Para usar `kubectl` sin escribir `-n mini-nortelog`:

```bash
kubectl config set-context --current --namespace=mini-nortelog
```

## 3. Problemas conocidos

| Síntoma | Causa probable | Solución |
|---------|----------------|----------|
| Pods en `ImagePullBackOff` | Los nodos no alcanzan Docker Hub | `make images` y después `kubectl -n mini-nortelog delete pods --all` |
| `make deploy` agota el tiempo y los agentes están `NotReady` | Con Docker/WSL recién reiniciado o varios clústeres activos, containerd no arranca | Parar los otros clústeres de k3d y subir los límites de inotify: `sudo sysctl -w fs.inotify.max_user_instances=512` y `sudo sysctl -w fs.inotify.max_user_watches=524288` (no persisten tras reiniciar WSL). Después `make destroy cluster images secret deploy test` |
| `make test` falla con HTTP 000 | Traefik aún no ha publicado las rutas | Esperar un minuto y repetir `make test` (ya reintenta hasta 2 min por host) |
| `postgres` en `Pending` | Su volumen está anclado a `agent-0`, que no está disponible | Arrancar ese nodo (`k3d node start k3d-mini-nortelog-agent-0`). Si hay que reconstruir el clúster, los datos se pierden |
| `No resources found in default namespace` | El contexto no tiene el namespace por defecto (se pierde al recrear el clúster) | `kubectl config set-context --current --namespace=mini-nortelog` |
| El puerto 8080 está en uso | Otro proceso lo ocupa | Averiguar cuál con `ss -ltnp \| grep 8080` y pararlo antes de `make cluster` |

## 4. Operación

| Acción | Comando | Efecto sobre los datos |
|--------|---------|------------------------|
| Parar el clúster | `make stop` | Se conservan |
| Arrancarlo | `make start` | Se conservan |
| Destruirlo | `make destroy` | **Se pierden** (los datos viven dentro de los contenedores de los nodos) |

## 5. Vuelta atrás

Si algo queda a medias, lo más rápido es empezar de cero:

```bash
make destroy cluster images secret deploy test
```

Ver también [`docs/pruebas.md`](../docs/pruebas.md) para el comportamiento esperado ante fallos.
