# mini-nortelog-k8s

![CI](https://github.com/Sergioromero5127/mini-nortelog-k8s/actions/workflows/ci.yml/badge.svg)

> **English summary.** A small Kubernetes lab for a fictional logistics company, NorteLog, running on a local k3d cluster (1 server, 2 agents).
> It deploys a static website, a load-balanced whoami service, PostgreSQL with a persistent volume and Adminer, all behind a Traefik Ingress.
> Everything is rebuilt with `make`, validated by a GitHub Actions pipeline, and its behaviour is documented in seven tests.

## 1. Resumen

Versión reducida de la infraestructura de NorteLog, una empresa ficticia de logística y transporte, sobre un clúster local de **k3d**. Es un proyecto formativo (ASIR): la empresa y sus datos son inventados.

Todo vive en el namespace `mini-nortelog` y se publica con un único Ingress de Traefik:

| Servicio | URL | Qué es |
|----------|-----|--------|
| web | http://web.nortelog.localhost:8080 | Página estática con nginx (2 réplicas, contenido en un ConfigMap) |
| envios | http://envios.nortelog.localhost:8080 | `traefik/whoami` (3 réplicas, con sondas de salud) |
| adminer | http://adminer.nortelog.localhost:8080 | Interfaz web para PostgreSQL |

## 2. Arquitectura

**Nivel 1: infraestructura.** El clúster son tres contenedores Docker (un server y dos agents) más un balanceador de k3d que publica el puerto 8080 del equipo.

```mermaid
flowchart LR
  U["Navegador o curl<br/>*.nortelog.localhost:8080"] --> LB["k3d-mini-nortelog-serverlb<br/>8080 en el equipo → 80"]
  subgraph D["Docker en WSL2: clúster k3d mini-nortelog"]
    LB --> S["server-0<br/>plano de control"]
    LB --> A0["agent-0"]
    LB --> A1["agent-1"]
  end
```

**Nivel 2: aplicación.** Dentro del namespace `mini-nortelog`, el Ingress enruta cada host a su Service.

```mermaid
flowchart LR
  ING["Ingress nortelog<br/>Traefik"] -->|"web."| SW["Service web"] --> PW["2 pods nginx"]
  ING -->|"envios."| SE["Service envios"] --> PE["3 pods whoami"]
  ING -->|"adminer."| SA["Service adminer"] --> PA["1 pod adminer"]
  PA --> SP["Service postgres"] --> PP["1 pod postgres 16.9"]
  PP --> PVC[("PVC postgres-data<br/>1Gi local-path")]
  SEC["Secret postgres-credentials<br/>creado desde .env"] -.-> PP
  CM["ConfigMap web-html"] -.-> PW
```

Las decisiones de diseño están en [`docs/adr/001-k3d.md`](docs/adr/001-k3d.md).

## 3. Tecnologías

| Componente | Versión fijada |
|------------|----------------|
| K3s (imagen de los nodos) | `rancher/k3s:v1.34.11-k3s1` |
| nginx | `nginx:1.27.5-alpine` |
| whoami | `traefik/whoami:v1.10.3` |
| PostgreSQL | `postgres:16.9-alpine` |
| Adminer | `adminer:4.8.1` |
| Ingress | Traefik, incluido en K3s |
| Almacenamiento | `local-path` (incluido en K3s) |
| CI | GitHub Actions: yamllint, kubeconform, gitleaks y un despliegue completo en k3d |

Ninguna imagen usa la etiqueta `latest`. Todos los manifiestos llevan las etiquetas `app: <nombre>` y `part-of: mini-nortelog`, y todos los contenedores definen `requests` y `limits`.

## 4. Requisitos

Versiones con las que se ha probado:

- Ubuntu sobre WSL2 con **15Gi** de RAM asignados a WSL
- Docker (servidor): **29.9.2**
- k3d version v5.9.0
- kubectl (cliente): v1.37.2
  (el servidor es K3s v1.34; kubectl admite una diferencia de ±1 versión menor, así que lo recomendable es usar una 1.33–1.35; el CI usa kubectl v1.34.2)
- GNU Make 4.3
- Git y, opcionalmente, la CLI de GitHub (`gh`)

El clúster arranca tres contenedores de nodo, así que conviene tener la memoria libre; con varios clústeres de k3d activos a la vez, los agentes pueden fallar al arrancar.

## 5. Puesta en marcha

```bash
git clone git@github.com:Sergioromero5127/mini-nortelog-k8s.git
cd mini-nortelog-k8s
cp .env.example .env        # edita .env y pon una contraseña real
make cluster secret deploy test
```

Si todo va bien, `make test` imprime tres líneas `OK` y las tres URLs de la sección 1 responden.

El fichero `.env` está en `.gitignore`: **nunca se sube a Git**. Solo se versiona `.env.example`. El Secret de PostgreSQL se crea en el clúster con `kubectl create secret --from-env-file=.env`, no existe como YAML en el repositorio.

| Objetivo | Qué hace |
|----------|----------|
| `make cluster` | Crea el clúster desde `k3d/cluster.yaml` |
| `make secret` | Crea el namespace y el Secret `postgres-credentials` desde `.env` |
| `make deploy` | Aplica `k8s/` con kustomize y espera a que los Deployments estén disponibles |
| `make test` | Comprueba que las 3 URLs devuelven HTTP 200 (espera hasta 2 min por host) |
| `make images` | Descarga las 4 imágenes en el Docker del equipo y las importa en el clúster |
| `make stop` / `make start` | Para y arranca el clúster conservando los datos |
| `make destroy` | Elimina el clúster y sus datos |

**Si los pods se quedan en `ImagePullBackOff`:** en algunos entornos (como WSL) los nodos de k3d no consiguen descargar de Docker Hub. Ejecuta `make images` tras `make cluster`, y después `make secret deploy test`.

La guía paso a paso, con comprobaciones, está en [`runbooks/RB-01-despliegue-desde-cero.md`](runbooks/RB-01-despliegue-desde-cero.md).

## 6. Estructura del repositorio

```text
.
├── .github/workflows/ci.yml        # pipeline: validar y desplegar
├── .env.example                    # plantilla de variables (el .env real no se versiona)
├── .yamllint                       # reglas de yamllint
├── Makefile
├── k3d/cluster.yaml                # definición del clúster
├── k8s/                            # manifiestos (kustomize)
│   ├── kustomization.yaml
│   ├── namespace.yaml
│   ├── ingress.yaml
│   ├── web/ envios/ postgres/ adminer/
├── docs/
│   ├── adr/001-k3d.md              # decisión de usar k3d
│   ├── pruebas.md                  # las 7 pruebas
│   └── evidencias/                 # salidas reales de cada prueba
├── runbooks/RB-01-despliegue-desde-cero.md
└── LICENSE
```

## 7. Pruebas y CI

Las siete pruebas, con comandos, salidas reales y conclusiones, están en [`docs/pruebas.md`](docs/pruebas.md).

| # | Prueba | Resultado |
|---|--------|-----------|
| 1 | Autorreparación | OK |
| 2 | Balanceo de carga | OK |
| 3 | Escalado 3 → 5 → 2 | OK |
| 4 | Actualización y rollback | OK, con un 502 puntual |
| 5 | Caída de un nodo | OK, con ventana de ~1 min y sin reequilibrio posterior |
| 6 | Persistencia en 3 niveles | Sobrevive al borrado del pod y a stop/start; se pierde al destruir el clúster |
| 7 | Reconstrucción total | 3 min 19 s |

El pipeline de GitHub Actions (`.github/workflows/ci.yml`) tiene dos trabajos: `validar` (yamllint, kubeconform y gitleaks) y `desplegar`, que crea un clúster k3d en el runner, despliega todo y ejecuta `make test`.

## 8. Limitaciones

- **Un solo servidor** de plano de control: si cae, el clúster deja de gestionarse.
- **PostgreSQL con una réplica** y almacenamiento `local-path`: el volumen está anclado a un nodo (`agent-0`) y los datos se pierden al destruir el clúster (prueba 6).
- **Sin reequilibrio** automático de pods al recuperarse un nodo (prueba 5).
- **Breve 502** justo tras una actualización de imagen, mientras el Ingress retira el pod antiguo (prueba 4).
- **Descarga de imágenes**: en WSL los nodos pueden no llegar a Docker Hub y hace falta `make images`.
- **Reinicios de Docker/WSL**: tras reiniciarlos, los agentes pueden no arrancar y suele ser más rápido reconstruir el clúster.
- Sin TLS, sin copias de seguridad y sin monitorización: es un laboratorio, no un entorno de producción.

## 9. Lo que he aprendido

- Un Deployment mantiene las réplicas declaradas, pero **no reparte de nuevo** los pods cuando un nodo vuelve.
- Un nodo caído tarda en detectarse y sus pods siguen figurando como `Running` unos 5 minutos antes de reprogramarse.
- Con `local-path`, los datos de PostgreSQL **viven dentro del nodo**: sobreviven al pod y a parar el clúster, pero no a destruirlo.
- Una actualización con una imagen que no existe no tumba el servicio, porque los pods antiguos siguen atendiendo hasta que el nuevo esté listo.
- Los pods nuevos tardan unos segundos en recibir tráfico del Ingress, y los tests de humo deben tolerar ese margen.
- Los secretos se crean desde `.env` en el clúster y nunca viajan por Git; gitleaks en el CI vigila que sea así.
- Dejar cada fase en su propia rama, issue y PR hace que el historial se pueda seguir.

## 10. Autor y licencia

Proyecto formativo de **Sergio** (ASIR). NorteLog es una empresa ficticia; ningún dato es real.

Licencia [MIT](LICENSE).
