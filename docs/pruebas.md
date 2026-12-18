# Pruebas del clúster mini-nortelog

**Entorno:** Ubuntu sobre WSL2, Docker, k3d v5.9.0, K3s `v1.34.11-k3s1`. Clúster `mini-nortelog` con 1 server y 2 agents. Namespace `mini-nortelog`. Fecha de las pruebas: 18-12-2026.

Cada prueba guarda su salida real en [`docs/evidencias/`](evidencias/). Los comandos se lanzan con el namespace por defecto (`kubectl config set-context --current --namespace=mini-nortelog`) y se seleccionan los pods con la etiqueta `app=<nombre>`.

| # | Prueba | Resultado |
|---|--------|-----------|
| 1 | Autorreparación | OK |
| 2 | Balanceo de carga | OK |
| 3 | Escalado 3 → 5 → 2 | OK |
| 4 | Actualización y rollback | OK, con un 502 puntual |
| 5 | Caída de un nodo | OK, con ventana de ~1 min y sin reequilibrio posterior |
| 6 | Persistencia en 3 niveles | 6a OK, 6b OK, 6c pierde los datos (esperado) |
| 7 | Reconstrucción total | OK en 3 min 19 s |

---

## Prueba 1. Autorreparación

**Objetivo:** comprobar que, si un pod muere, el Deployment crea otro sin intervención y el servicio sigue respondiendo.

**Procedimiento:** se borra uno de los 2 pods de `web` con `kubectl delete pod/<nombre> --wait=false`, se lista el estado justo después y 10 segundos más tarde, y se ejecuta `make test`.

**Resultado:** el pod borrado pasa a `Terminating` y en el mismo instante aparece uno nuevo (`ContainerCreating`). A los 10 s hay de nuevo 2 pods `Running`, el nuevo en otro nodo (`server-0`), y las 3 URLs responden 200.

```text
$ kubectl get pods -l app=web -o wide
NAME                   READY   STATUS    RESTARTS   AGE     IP          NODE                        NOMINATED NODE   READINESS GATES
web-596b59bd64-fp4d9   1/1     Running   0          4m27s   10.42.1.5   k3d-mini-nortelog-agent-1   <none>           <none>
web-596b59bd64-x5c7h   1/1     Running   0          4m27s   10.42.0.5   k3d-mini-nortelog-agent-0   <none>           <none>

$ kubectl delete pod/web-596b59bd64-fp4d9 --wait=false
pod "web-596b59bd64-fp4d9" deleted from mini-nortelog namespace

$ kubectl get pods -l app=web   (justo después)
NAME                   READY   STATUS              RESTARTS   AGE
web-596b59bd64-7f6bp   0/1     ContainerCreating   0          0s
web-596b59bd64-fp4d9   1/1     Terminating         0          4m28s
web-596b59bd64-x5c7h   1/1     Running             0          4m28s

$ kubectl get pods -l app=web -o wide   (10 s después)
NAME                   READY   STATUS    RESTARTS   AGE     IP          NODE                         NOMINATED NODE   READINESS GATES
web-596b59bd64-7f6bp   1/1     Running   0          10s     10.42.2.6   k3d-mini-nortelog-server-0   <none>           <none>
web-596b59bd64-x5c7h   1/1     Running   0          4m38s   10.42.0.5   k3d-mini-nortelog-agent-0    <none>           <none>

$ make test
OK   web.nortelog.localhost (HTTP 200)
OK   envios.nortelog.localhost (HTTP 200)
OK   adminer.nortelog.localhost (HTTP 200)
```

**Conclusión:** el ReplicaSet mantiene el número de réplicas declarado; el pod nuevo puede caer en un nodo distinto.

---

## Prueba 2. Balanceo de carga

**Objetivo:** comprobar que las peticiones se reparten entre las réplicas de `envios`.

**Procedimiento:** `traefik/whoami` devuelve su `Hostname` (el nombre del pod). Se hacen 30 peticiones a `envios.nortelog.localhost` y se cuenta cuántas atiende cada pod.

**Resultado:** 11, 9 y 10 peticiones en los 3 pods, un reparto casi uniforme.

```text
$ kubectl get pods -l app=envios -o wide
NAME                      READY   STATUS    RESTARTS   AGE    IP          NODE                         NOMINATED NODE   READINESS GATES
envios-568f8f4fdf-gcqtl   1/1     Running   0          5m9s   10.42.2.4   k3d-mini-nortelog-server-0   <none>           <none>
envios-568f8f4fdf-grqx6   1/1     Running   0          5m9s   10.42.1.4   k3d-mini-nortelog-agent-1    <none>           <none>
envios-568f8f4fdf-pd46l   1/1     Running   0          5m9s   10.42.0.3   k3d-mini-nortelog-agent-0    <none>           <none>

$ curl -s -H "Host: envios.nortelog.localhost" http://localhost:8080 | head -4
Hostname: envios-568f8f4fdf-pd46l
IP: 127.0.0.1
IP: ::1
IP: 10.42.0.3

$ 30 peticiones a envios y cuántas atiende cada pod
     11 Hostname: envios-568f8f4fdf-gcqtl
      9 Hostname: envios-568f8f4fdf-grqx6
     10 Hostname: envios-568f8f4fdf-pd46l
```

**Conclusión:** el Ingress de Traefik reparte la carga entre todas las réplicas listas del Service.

---

## Prueba 3. Escalado 3 → 5 → 2

**Objetivo:** escalar `envios` hacia arriba y hacia abajo sin parar el servicio.

**Procedimiento:** `kubectl scale deploy envios --replicas=5`, se espera a `rollout status`, se pausan 15 s, se lanzan 50 peticiones, se baja a 2 réplicas y se vuelve a 3, que es el valor declarado en el manifiesto.

**Resultado:** con 5 réplicas cada pod atiende exactamente 10 de las 50 peticiones. Al bajar a 2 quedan 2 pods `Running`, y al final vuelve a `3/3`.

```text
$ kubectl get deploy envios
NAME     READY   UP-TO-DATE   AVAILABLE   AGE
envios   3/3     3            3           77m

$ kubectl scale deploy envios --replicas=5
deployment.apps/envios scaled
Waiting for deployment "envios" rollout to finish: 3 out of 5 new replicas have been updated...
Waiting for deployment "envios" rollout to finish: 3 out of 5 new replicas have been updated...
Waiting for deployment "envios" rollout to finish: 3 of 5 updated replicas are available...
Waiting for deployment "envios" rollout to finish: 4 of 5 updated replicas are available...
deployment "envios" successfully rolled out
NAME                      READY   STATUS    RESTARTS   AGE   IP           NODE                         NOMINATED NODE   READINESS GATES
envios-568f8f4fdf-5grvx   1/1     Running   0          32m   10.42.2.13   k3d-mini-nortelog-server-0   <none>           <none>
envios-568f8f4fdf-8clpj   1/1     Running   0          24s   10.42.2.14   k3d-mini-nortelog-server-0   <none>           <none>
envios-568f8f4fdf-grqx6   1/1     Running   0          78m   10.42.1.4    k3d-mini-nortelog-agent-1    <none>           <none>
envios-568f8f4fdf-mslxh   1/1     Running   0          24s   10.42.0.11   k3d-mini-nortelog-agent-0    <none>           <none>
envios-568f8f4fdf-pd46l   1/1     Running   0          78m   10.42.0.3    k3d-mini-nortelog-agent-0    <none>           <none>

$ 50 peticiones con 5 réplicas (15 s después de escalar)
     10 Hostname: envios-568f8f4fdf-5grvx
     10 Hostname: envios-568f8f4fdf-8clpj
     10 Hostname: envios-568f8f4fdf-grqx6
     10 Hostname: envios-568f8f4fdf-mslxh
     10 Hostname: envios-568f8f4fdf-pd46l

$ kubectl scale deploy envios --replicas=2
deployment.apps/envios scaled
NAME                      READY   STATUS    RESTARTS   AGE
envios-568f8f4fdf-grqx6   1/1     Running   0          78m
envios-568f8f4fdf-pd46l   1/1     Running   0          78m

$ kubectl scale deploy envios --replicas=3   (vuelta al valor del manifiesto)
deployment.apps/envios scaled
Waiting for deployment "envios" rollout to finish: 2 out of 3 new replicas have been updated...
Waiting for deployment "envios" rollout to finish: 2 of 3 updated replicas are available...
deployment "envios" successfully rolled out
NAME     READY   UP-TO-DATE   AVAILABLE   AGE
envios   3/3     3            3           78m
```

**Observación:** en un primer intento, lanzando las peticiones nada más terminar el `scale`, el pod más nuevo (9 s de vida) no recibió ninguna: el Ingress tarda unos segundos en incorporar los pods nuevos. Por eso la prueba definitiva incluye una pausa de 15 s.

---

## Prueba 4. Actualización y rollback

**Objetivo:** actualizar la imagen de `web` sin cortar el servicio y volver atrás si algo sale mal.

**Procedimiento:**

1. Actualización válida: `kubectl set image deploy/web '*=nginx:1.27.4-alpine'`.
2. Actualización rota: `kubectl set image deploy/web '*=nginx:1.99.9-alpine'` (la etiqueta no existe).
3. `kubectl rollout undo deploy/web`.
4. `kubectl apply -k k8s` para volver a lo declarado en Git (`nginx:1.27.5-alpine`).

**Resultado:**

- La actualización válida termina en `successfully rolled out`.
- Con la imagen inexistente, el pod nuevo queda en `ImagePullBackOff`, pero los 2 pods antiguos siguen `Running` y la web responde 200: la estrategia de actualización gradual no retira los pods buenos hasta que el nuevo esté listo.
- `rollout undo` devuelve la versión anterior.
- `apply -k` restablece la imagen declarada en el manifiesto. Kubernetes avisa de que el `undo` no actualiza la anotación `last-applied-configuration`; por eso se termina con `apply -k`.

```text
$ imagen actual de web
nginx:1.27.5-alpine
$ kubectl set image deploy/web *=nginx:1.27.4-alpine   (actualización válida)
deployment.apps/web image updated
Waiting for deployment "web" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "web" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "web" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "web" rollout to finish: 1 old replicas are pending termination...
Waiting for deployment "web" rollout to finish: 1 old replicas are pending termination...
deployment "web" successfully rolled out
imagen: nginx:1.27.4-alpine   HTTP: 502

$ kubectl set image deploy/web *=nginx:1.99.9-alpine   (actualización rota)
deployment.apps/web image updated
NAME                   READY   STATUS             RESTARTS   AGE
web-59848f7bc-djhfh    0/1     ImagePullBackOff   0          24s
web-6d7fb6bbfc-4bmrs   1/1     Running            0          29s
web-6d7fb6bbfc-xfxsm   1/1     Running            0          31s
HTTP durante la actualización rota: 200

$ kubectl rollout history deploy/web
deployment.apps/web 
REVISION  CHANGE-CAUSE
1         <none>
2         <none>
3         <none>


$ kubectl rollout undo deploy/web
Warning: resource deployments/web was previously managed with 'kubectl apply'. Rolling back will not update the kubectl.kubernetes.io/last-applied-configuration annotation, which may cause unexpected behavior on future 'kubectl apply' operations. Consider using 'kubectl apply' with your previous configuration file instead.
deployment.apps/web rolled back
deployment "web" successfully rolled out
NAME                   READY   STATUS        RESTARTS   AGE
web-59848f7bc-djhfh    0/1     Terminating   0          25s
web-6d7fb6bbfc-4bmrs   1/1     Running       0          30s
web-6d7fb6bbfc-xfxsm   1/1     Running       0          32s
imagen: nginx:1.27.4-alpine   HTTP: 200

$ kubectl apply -k k8s   (vuelta a lo declarado en Git)
configmap/web-html unchanged
service/web unchanged
deployment.apps/adminer unchanged
deployment.apps/envios unchanged
deployment.apps/postgres unchanged
deployment.apps/web configured
Waiting for deployment "web" rollout to finish: 0 out of 2 new replicas have been updated...
Waiting for deployment "web" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "web" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "web" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "web" rollout to finish: 1 old replicas are pending termination...
Waiting for deployment "web" rollout to finish: 1 old replicas are pending termination...
deployment "web" successfully rolled out
imagen: nginx:1.27.5-alpine   HTTP: 504
```

**Observación:** justo después de la actualización válida, una comprobación devolvió `HTTP 502` aunque `rollout status` ya indicaba éxito. Es un fallo breve mientras el Ingress deja de enviar tráfico al pod antiguo; en la comprobación siguiente la web respondía 200. No se ha mitigado (por ejemplo con un `preStop`), y queda como limitación conocida. El historial muestra `CHANGE-CAUSE <none>` porque no se anotan las causas de cada revisión.

---

## Prueba 5. Caída de un nodo

**Objetivo:** ver cómo reacciona el clúster cuando un nodo desaparece.

**Procedimiento:** se registra el estado inicial, se para el nodo con `k3d node stop k3d-mini-nortelog-agent-1` y se observa cada 15 s el estado de los nodos, el recuento de pods por estado, las 3 URLs y `pg_isready`. Después se arranca con `k3d node start k3d-mini-nortelog-agent-1`. En este momento PostgreSQL corría en `agent-0`, es decir, en otro nodo.

**Resultado (cronología aproximada):**

- Durante los primeros ~40 s tras la parada hubo peticiones intermitentes con error (`000`): el Ingress aún enviaba tráfico a pods del nodo caído.
- Al cabo de ~1 min el nodo pasa a `NotReady`. A partir de ahí `web`, `envios` y `adminer` responden siempre 200 y PostgreSQL sigue disponible.
- Los pods del nodo caído siguen figurando como `Running` unos 5 minutos (tiempo de tolerancia por defecto de Kubernetes, 300 s). Pasado ese plazo pasan a `Terminating` y se crean sustitutos en los nodos sanos.
- Al arrancar de nuevo el nodo, vuelve a `Ready` en menos de 1 minuto, pero **los pods no se reequilibran**: los sustitutos se quedan donde están y el nodo recuperado queda vacío.

```text
NAME                        READY   STATUS    RESTARTS   AGE     IP           NODE                         NOMINATED NODE   READINESS GATES
adminer-76cf559ddf-8ms9m    1/1     Running   0          4m56s   10.42.2.30   k3d-mini-nortelog-server-0   <none>           <none>
envios-568f8f4fdf-9fd98     1/1     Running   0          4m56s   10.42.2.31   k3d-mini-nortelog-server-0   <none>           <none>
envios-568f8f4fdf-d2pzv     1/1     Running   0          4m56s   10.42.0.29   k3d-mini-nortelog-agent-0    <none>           <none>
envios-568f8f4fdf-vb9l9     1/1     Running   0          4m56s   10.42.1.22   k3d-mini-nortelog-agent-1    <none>           <none>
postgres-6bfd9cf6ff-9dmmn   1/1     Running   0          4m56s   10.42.0.34   k3d-mini-nortelog-agent-0    <none>           <none>
web-596b59bd64-55b5k        1/1     Running   0          4m56s   10.42.0.30   k3d-mini-nortelog-agent-0    <none>           <none>
web-596b59bd64-p6mzs        1/1     Running   0          4m56s   10.42.1.23   k3d-mini-nortelog-agent-1    <none>           <none>
```

```text
10:41:19 | nodos: agent-0=Ready agent-1=Ready server-0=Ready | pods: Running=7 | web=200 envios=000 adminer=200 postgres=ok
10:41:38 | nodos: agent-0=Ready agent-1=Ready server-0=Ready | pods: Running=7 | web=000 envios=200 adminer=200 postgres=ok
10:41:55 | nodos: agent-0=Ready agent-1=Ready server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:42:10 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:42:27 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:42:43 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:43:00 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:43:16 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:43:33 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:43:49 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:44:06 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:44:22 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:44:39 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:44:54 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:45:11 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:45:27 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:45:44 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:46:00 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:46:18 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:46:33 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:46:52 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Terminating=2 Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:47:09 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Terminating=2 Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:47:28 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Terminating=2 Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:47:43 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Terminating=2 Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:48:01 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Terminating=2 Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:48:16 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Terminating=2 Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:48:33 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Terminating=2 Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:48:49 | nodos: agent-0=Ready agent-1=NotReady server-0=Ready | pods: Terminating=2 Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:49:47 | nodos: agent-0=Ready agent-1=Ready server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:50:03 | nodos: agent-0=Ready agent-1=Ready server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:50:54 | nodos: agent-0=Ready agent-1=Ready server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:51:09 | nodos: agent-0=Ready agent-1=Ready server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:51:25 | nodos: agent-0=Ready agent-1=Ready server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:51:39 | nodos: agent-0=Ready agent-1=Ready server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:51:56 | nodos: agent-0=Ready agent-1=Ready server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:52:10 | nodos: agent-0=Ready agent-1=Ready server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:52:26 | nodos: agent-0=Ready agent-1=Ready server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
10:52:41 | nodos: agent-0=Ready agent-1=Ready server-0=Ready | pods: Running=7 | web=200 envios=200 adminer=200 postgres=ok
```

```text
NAME                        READY   STATUS    RESTARTS   AGE     IP           NODE                         NOMINATED NODE   READINESS GATES
adminer-76cf559ddf-8ms9m    1/1     Running   0          17m     10.42.2.30   k3d-mini-nortelog-server-0   <none>           <none>
envios-568f8f4fdf-9fd98     1/1     Running   0          17m     10.42.2.31   k3d-mini-nortelog-server-0   <none>           <none>
envios-568f8f4fdf-d2pzv     1/1     Running   0          17m     10.42.0.29   k3d-mini-nortelog-agent-0    <none>           <none>
envios-568f8f4fdf-tjzbz     1/1     Running   0          6m26s   10.42.2.34   k3d-mini-nortelog-server-0   <none>           <none>
postgres-6bfd9cf6ff-9dmmn   1/1     Running   0          17m     10.42.0.34   k3d-mini-nortelog-agent-0    <none>           <none>
web-596b59bd64-55b5k        1/1     Running   0          17m     10.42.0.30   k3d-mini-nortelog-agent-0    <none>           <none>
web-596b59bd64-wjg86        1/1     Running   0          6m26s   10.42.2.33   k3d-mini-nortelog-server-0   <none>           <none>
```

**Conclusión:** las aplicaciones con varias réplicas siguen funcionando, con una ventana inicial de ~1 min con errores puntuales. Kubernetes no reequilibra pods por sí solo cuando el nodo vuelve.

**Observación adicional:** en una incidencia anterior (tras reiniciar Docker/WSL, con los agentes en `NotReady`) el pod de PostgreSQL se quedó en `Pending`. Su volumen está anclado al nodo `agent-0` (ver prueba 6), así que no puede arrancar en otro. Esa evidencia no se guardó en fichero.

---

## Prueba 6. Persistencia en tres niveles

**Objetivo:** saber exactamente qué ciclos de vida sobreviven los datos de PostgreSQL.

**Preparación:** se crea la tabla `envios` y se insertan 3 filas.

```text
CREATE TABLE
INSERT 0 3
 id |  destino  |   estado    
----+-----------+-------------
  1 | Bilbao    | En reparto
  2 | Santander | En tránsito
  3 | Oviedo    | Entregado
(3 rows)

```

### 6a. Borrar el pod

Se borra el pod de PostgreSQL. El Deployment crea otro, que vuelve a montar el mismo PVC.

**Resultado:** el pod nuevo arranca en `agent-0` y las 3 filas siguen ahí.

```text
$ kubectl get pods -l app=postgres -o wide   (antes)
NAME                        READY   STATUS    RESTARTS   AGE   IP           NODE                        NOMINATED NODE   READINESS GATES
postgres-6bfd9cf6ff-9dmmn   1/1     Running   0          19m   10.42.0.34   k3d-mini-nortelog-agent-0   <none>           <none>

$ kubectl delete pod -l app=postgres
pod "postgres-6bfd9cf6ff-9dmmn" deleted from mini-nortelog namespace
Waiting for deployment "postgres" rollout to finish: 0 of 1 updated replicas are available...
deployment "postgres" successfully rolled out

$ kubectl get pods -l app=postgres -o wide   (después: Pod nuevo)
NAME                        READY   STATUS    RESTARTS   AGE   IP           NODE                        NOMINATED NODE   READINESS GATES
postgres-6bfd9cf6ff-99xp2   1/1     Running   0          8s    10.42.0.35   k3d-mini-nortelog-agent-0   <none>           <none>

$ SELECT * FROM envios;
 id |  destino  |   estado    
----+-----------+-------------
  1 | Bilbao    | En reparto
  2 | Santander | En tránsito
  3 | Oviedo    | Entregado
(3 rows)

```

### 6b. `make stop` y `make start`

Se para el clúster entero y se vuelve a arrancar, de modo que los contenedores de los nodos se conservan.

**Resultado:** todos los Deployments vuelven a estar disponibles y las 3 filas siguen ahí.

```text
$ make stop
k3d cluster stop mini-nortelog
[36mINFO[0m[0001] Stopping cluster 'mini-nortelog'             
[36mINFO[0m[0021] Stopped cluster 'mini-nortelog'              

$ make start
k3d cluster start mini-nortelog
[36mINFO[0m[0001] Using the k3d-tools node to gather environment information 
[36mINFO[0m[0001] Starting new tools node...                   
[36mINFO[0m[0001] Starting node 'k3d-mini-nortelog-tools'      
[36mINFO[0m[0002] HostIP: using network gateway 172.24.0.1 address 
[36mINFO[0m[0002] Starting cluster 'mini-nortelog'             
[36mINFO[0m[0002] Starting servers...                          
[36mINFO[0m[0004] Starting node 'k3d-mini-nortelog-server-0'   
[36mINFO[0m[0011] Starting agents...                           
[36mINFO[0m[0013] Starting node 'k3d-mini-nortelog-agent-1'    
[36mINFO[0m[0013] Starting node 'k3d-mini-nortelog-agent-0'    
[36mINFO[0m[0016] Starting helpers...                          
[36mINFO[0m[0016] Starting node 'k3d-mini-nortelog-serverlb'   
[36mINFO[0m[0023] Injecting records for hostAliases (incl. host.k3d.internal) and for 4 network members into CoreDNS configmap... 
[36mINFO[0m[0026] Started cluster 'mini-nortelog'              

$ kubectl wait --for=condition=available deployment --all
deployment.apps/adminer condition met
deployment.apps/envios condition met
deployment.apps/postgres condition met
deployment.apps/web condition met

$ SELECT * FROM envios;
 id |  destino  |   estado    
----+-----------+-------------
  1 | Bilbao    | En reparto
  2 | Santander | En tránsito
  3 | Oviedo    | Entregado
(3 rows)

```

### Dónde están realmente los datos

La StorageClass `local-path` crea un PV de tipo `local` con `nodeAffinity` hacia `k3d-mini-nortelog-agent-0` y política de reclamación `Delete`. Los datos están en una carpeta de `/var/lib/rancher/k3s/storage/` **dentro del contenedor Docker del nodo**, y esa ruta es un volumen Docker de ese contenedor.

```text
Postgres corre en el nodo: k3d-mini-nortelog-agent-0

$ kubectl get pv (tipo de volumen y nodo al que está atado)
    local:
      path: /var/lib/rancher/k3s/storage/pvc-46e7480b-6f79-49ec-b873-f9edc6fc1456_mini-nortelog_postgres-data
    nodeAffinity:
      required:
        nodeSelectorTerms:
        - matchExpressions:
          - key: kubernetes.io/hostname
            operator: In
            values:
            - k3d-mini-nortelog-agent-0
    persistentVolumeReclaimPolicy: Delete
    storageClassName: local-path
    volumeMode: Filesystem
  status:
    lastPhaseTransitionTime: "2026-12-18T09:38:30Z"

$ docker exec k3d-mini-nortelog-agent-0 ls /var/lib/rancher/k3s/storage
pvc-46e7480b-6f79-49ec-b873-f9edc6fc1456_mini-nortelog_postgres-data

$ docker inspect k3d-mini-nortelog-agent-0 (montajes del contenedor del nodo)
volume  /k3d/images
volume  /var/log
volume  /var/lib/cni
volume  /var/lib/kubelet
volume  /var/lib/rancher/k3s

```

### 6c. `make destroy` y reconstrucción

Se destruye el clúster y se vuelve a crear con `make destroy cluster images secret deploy test`.

**Resultado:** el pod de PostgreSQL arranca, pero la tabla `envios` ya no existe.

```text
$ kubectl get pods -o wide
NAME                        READY   STATUS    RESTARTS   AGE    IP          NODE                         NOMINATED NODE   READINESS GATES
adminer-76cf559ddf-jd8k9    1/1     Running   0          2m3s   10.42.1.3   k3d-mini-nortelog-agent-1    <none>           <none>
envios-568f8f4fdf-9hhpq     1/1     Running   0          2m3s   10.42.2.4   k3d-mini-nortelog-server-0   <none>           <none>
envios-568f8f4fdf-qdzsv     1/1     Running   0          2m3s   10.42.0.4   k3d-mini-nortelog-agent-0    <none>           <none>
envios-568f8f4fdf-rmv9r     1/1     Running   0          2m3s   10.42.1.5   k3d-mini-nortelog-agent-1    <none>           <none>
postgres-6bfd9cf6ff-78qv9   1/1     Running   0          2m3s   10.42.0.7   k3d-mini-nortelog-agent-0    <none>           <none>
web-596b59bd64-2ssm5        1/1     Running   0          2m3s   10.42.0.5   k3d-mini-nortelog-agent-0    <none>           <none>
web-596b59bd64-j8vq7        1/1     Running   0          2m3s   10.42.1.4   k3d-mini-nortelog-agent-1    <none>           <none>

$ SELECT * FROM envios;
ERROR:  relation "envios" does not exist
LINE 1: SELECT * FROM envios;
                      ^
command terminated with exit code 1
```

### Resumen de la prueba 6

| Nivel | Qué se elimina | Qué ocurre con los datos |
|-------|----------------|--------------------------|
| 6a | El pod | Se conservan: el PVC y su volumen siguen existiendo |
| 6b | Nada (se paran y arrancan los contenedores de los nodos) | Se conservan: el volumen de Docker persiste |
| 6c | El clúster, con los contenedores de los nodos y sus volúmenes | Se pierden |

**Conclusión:** con `local-path` los datos viven y mueren con los contenedores de los nodos. Es válido para un entorno de laboratorio, pero no ofrece protección frente a la destrucción del clúster ni frente a la pérdida de `agent-0`. Para datos que importen haría falta almacenamiento externo al clúster o copias de seguridad.

---

## Prueba 7. Reconstrucción total

**Objetivo:** medir cuánto se tarda en pasar de nada a las 3 URLs funcionando.

**Procedimiento:** `time make destroy cluster images secret deploy test`, con `.env` ya presente.

**Resultado:** **3 min 19 s** en total, con las 3 URLs respondiendo 200.

```text
k3d cluster delete mini-nortelog
[36mINFO[0m[0002] Deleting cluster 'mini-nortelog'             
[36mINFO[0m[0009] Deleting cluster network 'k3d-mini-nortelog' 
[36mINFO[0m[0010] Deleting 1 attached volumes...               
[36mINFO[0m[0010] Removing cluster details from default kubeconfig... 
[36mINFO[0m[0010] Removing standalone kubeconfig file (if there is one)... 
[36mINFO[0m[0010] Successfully deleted cluster mini-nortelog!  
k3d cluster create --config k3d/cluster.yaml
[36mINFO[0m[0000] Using config file k3d/cluster.yaml (k3d.io/v1alpha5#simple) 
[36mINFO[0m[0000] portmapping '8080:80' targets the loadbalancer: defaulting to [servers:*:proxy agents:*:proxy] 
[36mINFO[0m[0000] Prep: Network                                
[36mINFO[0m[0000] Created network 'k3d-mini-nortelog'          
[36mINFO[0m[0000] Created image volume k3d-mini-nortelog-images 
[36mINFO[0m[0000] Starting new tools node...                   
[36mINFO[0m[0001] Creating node 'k3d-mini-nortelog-server-0'   
[36mINFO[0m[0001] Starting node 'k3d-mini-nortelog-tools'      
[36mINFO[0m[0002] Creating node 'k3d-mini-nortelog-agent-0'    
[36mINFO[0m[0002] Creating node 'k3d-mini-nortelog-agent-1'    
[36mINFO[0m[0003] Creating LoadBalancer 'k3d-mini-nortelog-serverlb' 
[36mINFO[0m[0004] Using the k3d-tools node to gather environment information 
[36mINFO[0m[0005] HostIP: using network gateway 172.24.0.1 address 
[36mINFO[0m[0005] Starting cluster 'mini-nortelog'             
[36mINFO[0m[0005] Starting servers...                          
[36mINFO[0m[0009] Starting node 'k3d-mini-nortelog-server-0'   
[36mINFO[0m[0015] Starting agents...                           
[36mINFO[0m[0016] Starting node 'k3d-mini-nortelog-agent-1'    
[36mINFO[0m[0016] Starting node 'k3d-mini-nortelog-agent-0'    
[36mINFO[0m[0020] Starting helpers...                          
[36mINFO[0m[0021] Starting node 'k3d-mini-nortelog-serverlb'   
[36mINFO[0m[0027] Injecting records for hostAliases (incl. host.k3d.internal) and for 4 network members into CoreDNS configmap... 
[36mINFO[0m[0030] Cluster 'mini-nortelog' created successfully! 
[36mINFO[0m[0031] You can now use it like this:                
kubectl cluster-info
1.27.5-alpine: Pulling from library/nginx
Digest: sha256:65645c7bb6a0661892a8b03b89d0743208a18dd2f3f17a54ef4b76fb8e2f2a10
Status: Image is up to date for nginx:1.27.5-alpine
docker.io/library/nginx:1.27.5-alpine
v1.10.3: Pulling from traefik/whoami
Digest: sha256:43a68d10b9dfcfc3ffbfe4dd42100dc9aeaf29b3a5636c856337a5940f1b4f1c
Status: Image is up to date for traefik/whoami:v1.10.3
docker.io/traefik/whoami:v1.10.3
16.9-alpine: Pulling from library/postgres
Digest: sha256:7c688148e5e156d0e86df7ba8ae5a05a2386aaec1e2ad8e6d11bdf10504b1fb7
Status: Image is up to date for postgres:16.9-alpine
docker.io/library/postgres:16.9-alpine
4.8.1: Pulling from library/adminer
Digest: sha256:34d37131366c5aa84e1693dbed48593ed6f95fb450b576c1a7a59d3a9c9e8802
Status: Image is up to date for adminer:4.8.1
docker.io/library/adminer:4.8.1
docker save --platform linux/amd64 -o /tmp/mini-nortelog-images.tar nginx:1.27.5-alpine traefik/whoami:v1.10.3 postgres:16.9-alpine adminer:4.8.1
k3d image import /tmp/mini-nortelog-images.tar -c mini-nortelog
[36mINFO[0m[0002] Importing image(s) into cluster 'mini-nortelog' 
[36mINFO[0m[0002] Starting new tools node...                   
[36mINFO[0m[0004] Starting node 'k3d-mini-nortelog-tools'      
[36mINFO[0m[0004] Saving 1 tarball(s) to shared image volume... 
[36mINFO[0m[0005] Importing images into nodes...               
[36mINFO[0m[0005] Importing images from tarball '/k3d/images/k3d-mini-nortelog-images-20261218110938-file-mini-nortelog-images.tar' into node 'k3d-mini-nortelog-server-0'... 
[36mINFO[0m[0005] Importing images from tarball '/k3d/images/k3d-mini-nortelog-images-20261218110938-file-mini-nortelog-images.tar' into node 'k3d-mini-nortelog-agent-1'... 
[36mINFO[0m[0005] Importing images from tarball '/k3d/images/k3d-mini-nortelog-images-20261218110938-file-mini-nortelog-images.tar' into node 'k3d-mini-nortelog-agent-0'... 
[36mINFO[0m[0016] Removing the tarball(s) from image volume... 
[36mINFO[0m[0018] Removing k3d-tools node...                   
[36mINFO[0m[0019] Successfully imported image(s)               
[36mINFO[0m[0019] Successfully imported 1 image(s) into 1 cluster(s) 
rm -f /tmp/mini-nortelog-images.tar
kubectl create namespace mini-nortelog --dry-run=client -o yaml | kubectl apply -f -
namespace/mini-nortelog created
kubectl -n mini-nortelog create secret generic postgres-credentials --from-env-file=.env --dry-run=client -o yaml | kubectl apply -f -
secret/postgres-credentials created
kubectl -n mini-nortelog label secret postgres-credentials app=postgres part-of=mini-nortelog --overwrite
secret/postgres-credentials labeled
kubectl apply -k k8s
namespace/mini-nortelog configured
configmap/web-html created
service/adminer created
service/envios created
service/postgres created
service/web created
persistentvolumeclaim/postgres-data created
deployment.apps/adminer created
deployment.apps/envios created
deployment.apps/postgres created
deployment.apps/web created
ingress.networking.k8s.io/nortelog created
kubectl -n mini-nortelog wait --for=condition=available deployment --all --timeout=180s
deployment.apps/adminer condition met
deployment.apps/envios condition met
deployment.apps/postgres condition met
deployment.apps/web condition met
OK   web.nortelog.localhost (HTTP 200)
OK   envios.nortelog.localhost (HTTP 200)
OK   adminer.nortelog.localhost (HTTP 200)

real	3m19.128s
user	0m1.709s
sys	0m4.132s
```

**Nota:** en un primer intento (2 min 38 s) `make test` falló con `HTTP 000` en `web`, porque Traefik tardaba más de los 40 s que entonces esperaba el test en publicar la ruta de un clúster recién creado. Se corrigió ampliando la espera a 2 minutos por host (PR #16) y la prueba se repitió; el fichero de evidencia corresponde a la repetición.

---

## Observaciones generales

- **Imágenes:** en este entorno los nodos de k3d no siempre pueden descargar de Docker Hub, por eso `make images` las importa desde el Docker del anfitrión.
- **Reinicios de Docker/WSL:** tras reiniciarlos, los agentes pudieron quedarse sin arrancar y reconstruir el clúster fue más rápido que repararlo.
- **PostgreSQL** tiene una sola réplica y su volumen está anclado a un nodo.
