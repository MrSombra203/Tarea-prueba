# Despliegue con Argo Rollouts (Canary y Blue-Green)

Este proyecto se empaqueta como imagen Docker y se despliega en Kubernetes
con **Argo Rollouts**, con dos estrategias disponibles:

- `k8s/canary/` — despliegue **canary** (25% -> análisis -> 50% -> 100%)
- `k8s/bluegreen/` — despliegue **blue-green** (azul activa, verde en pausa
  con vista previa y análisis antes de promocionar)

La imagen arranca la clase `com.altermann.Saboreate.run.Saboreate`, que inicia
HSQLDB (puerto 1666, datos en `/app/data`) y el Tomcat embebido (puerto 8080,
contexto `/Saboreate`). La app queda en `http://<host>:8080/Saboreate/`.

## 1. Requisitos

- Docker, `kubectl`, un clúster (minikube, kind, Docker Desktop, etc.)
- Controlador de Argo Rollouts instalado en el clúster:

```powershell
kubectl create namespace argo-rollouts
kubectl apply -n argo-rollouts -f https://github.com/argoproj/argo-rollouts/releases/latest/download/install.yaml
```

- (Opcional pero recomendado) plugin de línea de comandos:

https://argo-rollouts.readthedocs.io/en/stable/features/kubectl-plugin/

## 2. Construir y cargar la imagen

```powershell
docker build -t saboreate:1.0.0 .
```

Si usas un clúster local:

```powershell
# minikube
minikube image load saboreate:1.0.0

# kind
kind load docker-image saboreate:1.0.0
```

Si usas un registro remoto (GHCR, Docker Hub, etc.), etiqueta la imagen con
la ruta del registro, haz push y actualiza el campo `image:` de los
manifiestos `rollout-canary.yaml` / `rollout-bluegreen.yaml` con esa ruta.

## 3. Despliegue canary

```powershell
kubectl apply -f k8s/canary/
kubectl argo rollouts get rollout saboreate --watch
```

Progreso del rollout canary:

1. `setWeight: 25` — 1 de 4 pods ejecuta la nueva versión y el servicio
   `saboreate` reparte el tráfico por proporción de pods.
2. `analysis` — el AnalysisTemplate hace peticiones HTTP al servicio
   `saboreate-canary` (URL cualificada con el namespace, porque la pide
   el controlador, que vive en `argo-rollouts`); si no responde 2xx, el
   rollout se aborta y vuelve a la versión estable.
3. `pause: 60s` — ventana de observación al 25%.
4. `setWeight: 50` + pausa — 2 de 4 pods con la nueva versión.
5. Promoción al 100% y retirada de la versión anterior.

Para ver la versión canary por separado:

```powershell
kubectl port-forward svc/saboreate-canary 8081:8080
# abrir http://localhost:8081/Saboreate/
```

## 4. Despliegue blue-green

Aplica los manifiestos de `k8s/bluegreen/` **en lugar** de los de canary
(ambos definen el mismo Rollout `saboreate`; aplicar uno sustituye al otro):

```powershell
kubectl delete rollout saboreate
kubectl apply -f k8s/bluegreen/
kubectl argo rollouts get rollout saboreate --watch
```

Progreso del rollout blue-green:

1. La nueva versión (verde) se despliega completa junto a la activa (azul);
   los usuarios siguen entrando por el servicio `saboreate`.
2. `prePromotionAnalysis` comprueba la salud de la verde a través del
   servicio `saboreate-preview` (URL cualificada con el namespace, porque
   la pide el controlador desde `argo-rollouts`).
3. `autoPromotionEnabled: false` — el rollout queda en pausa esperando
   promoción manual.
4. Al promover, el selector del servicio activo pasa de la azul a la verde;
   la azul se conserva `scaleDownDelaySeconds: 60` y luego se escala a cero.

Para inspeccionar la verde antes de promocionar:

```powershell
kubectl port-forward svc/saboreate-preview 8081:8080
# abrir http://localhost:8081/Saboreate/
```

## 5. Operaciones del rollout

```powershell
# Promover la siguiente fase / la versión en pausa
kubectl argo rollouts promote saboreate

# Pausar / reanudar el progreso
kubectl argo rollouts pause saboreate
kubectl argo rollouts unpause saboreate

# Abortir un despliegue en curso (vuelve a la versión estable)
kubectl argo rollouts abort saboreate

# Deshacer a la revisión anterior (ya promovida)
kubectl argo rollouts undo saboreate

# Historial de revisiones
kubectl argo rollouts history saboreate

# Panel visual
kubectl argo rollouts dashboard
```

## 6. Publicar una nueva versión

1. Construye la imagen con una etiqueta nueva:
   `docker build -t saboreate:1.1.0 .` y cárgala al clúster o registro.
2. Actualiza `image:` en `k8s/canary/rollout-canary.yaml` (o en
   `k8s/bluegreen/rollout-bluegreen.yaml`) a `saboreate:1.1.0`.
3. `kubectl apply -f k8s/canary/` (o `-f k8s/bluegreen/`).
4. Observa el despliegue con `kubectl argo rollouts get rollout saboreate --watch`.

Las etiquetas de imagen son inmutables: cambiar la etiqueta es lo que
dispara el nuevo despliegue.

## 7. Cambiar de estrategia

| De | A | Acción |
|----|---|--------|
| canary | blue-green | `kubectl apply -f k8s/bluegreen/` |
| blue-green | canary | `kubectl apply -f k8s/canary/` |

Al cambiar de estrategia el rollout se reinicia con la nueva definición.

## 8. Notas

- La base de datos HSQLDB vive dentro del pod (volumen `emptyDir`); al
  recrearse el pod los datos se pierden y OpenXava recrea el esquema
  (`schema-generation: update`). Para persistencia real, monta un PVC en
  `/app/data` o pasa la app a una base externa (MySQL/PostgreSQL)
  descomentando su entrada en `src/main/webapp/META-INF/context.xml` y en el
  `pom.xml`.
- Los servicios usan puerto 8080 directo; si pones un ingress delante,
  apúntalo al servicio `saboreate`.
