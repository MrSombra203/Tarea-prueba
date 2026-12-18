# Guion de demo: Argo Rollouts canary y blue-green en Saboreate

Demostración ejecutada y verificada sobre minikube (Kubernetes v1.33) con el
controlador de Argo Rollouts y las imágenes:

- `saboreate:1.0.0` — versión estable (interfaz sin estilo propio)
- `saboreate:2.0.0` — misma app con `custom.css` de fondo verde
  (`#b8e6b8`), construida solo para la demo; el cambio de color es el
  "marker" que permite ver qué versión atiende cada petición HTTP.

## Preparación

```powershell
minikube start --memory=4096 --cpus=2
kubectl create namespace argo-rollouts
kubectl apply --server-side --force-conflicts -n argo-rollouts `
  -f https://github.com/argoproj/argo-rollouts/releases/latest/download/install.yaml

docker build -t saboreate:1.0.0 .
# Para la 2.0.0: pon el CSS de fondo verde en
# src/main/webapp/xava/style/custom.css, construye y revierte el cambio.
minikube image load saboreate:1.0.0 saboreate:2.0.0
```

Sonda de tráfico (cuenta cuántas respuestas son de cada versión):

```powershell
kubectl run demo-client --image=curlimages/curl:8.8.0 --restart=Never -- sh -c '<bucle curl cada 10s contra http://saboreate:8080/Saboreate/xava/style/custom.css contando apariciones del marker>'
```

## Parte 1 — despliegue canary

```powershell
kubectl apply -f k8s/canary/
kubectl argo rollouts get rollout saboreate --watch   # base sana: 4 pods 1.0.0
kubectl argo rollouts set image saboreate saboreate=saboreate:2.0.0
```

Momentos para mostrar (resultado real de la ejecución):

| Momento | Salida observada |
|---|---|
| 25% | `Step: 1/5, SetWeight: 25, ActualWeight: 25`; pods: 1x `2.0.0` + 3x `1.0.0`; el cliente empieza a recibir respuestas v2 |
| Análisis | AnalysisRun `Successful`: el controlador hace GET a `http://saboreate-canary.default.svc.cluster.local:8080/Saboreate/` y recibe 2xx |
| 50% | `Status: Paused`, `Step: 4/5, SetWeight: 50`; pods: 2x `2.0.0` + 2x `1.0.0`; cliente con ~15% de respuestas v2 acumuladas |
| Final | `Status: Healthy`, `saboreate:2.0.0 (stable)`; 4 pods `2.0.0`; toda petición sirve la nueva versión |

Canal de inspección durante el canary:

```powershell
kubectl port-forward svc/saboreate-canary 8081:8080
# http://localhost:8081/Saboreate/ muestra la versión nueva en verde
```

Comportamiento de seguridad (demostrado en las pasadas de prueba): si el
análisis no pasa, el rollout se aborta solo y el servicio sigue sirviendo la
versión estable; `kubectl argo rollouts retry saboreate` reintenta.

## Parte 2 — despliegue blue-green

```powershell
kubectl apply -f k8s/bluegreen/
kubectl argo rollouts get rollout saboreate --watch   # azul activa: 1.0.0
kubectl argo rollouts set image saboreate saboreate=saboreate:2.0.0
```

1. La verde (2.0.0) se despliega completa en paralelo: pods `2x 2.0.0` (preview)
   junto a `2x 1.0.0` (activa).
2. Estado: `Paused`, mensaje `BlueGreenPause`. Los usuarios siguen en la azul.
3. Contraste de canales (salida real de la ejecución):

```text
== servicio activo (usuarios) ==     == servicio preview (verde) ==
Pon aquÌ tu propio estilo            background: #b8e6b8 !important;
                                      }
```

4. Promoción manual:

```powershell
kubectl argo rollouts promote saboreate
```

5. Resultado observado: el servicio activo pasa a servir el CSS verde, el
   estado queda `Healthy` con `saboreate:2.0.0 (stable, active)` y la azul
   se escala a cero tras `scaleDownDelaySeconds: 60`.

## Notas de la ejecución

- Los AnalysisTemplates usan URLs con
  `saboreate-canary.default.svc.cluster.local` /
  `saboreate-preview.default.svc.cluster.local`: el AnalysisRun lo ejecuta el
  controlador desde `argo-rollouts`, y sin el namespace el DNS no resuelve.
- Sin `successCondition`, el proveedor web ya considera éxito cualquier 2xx
  y error cualquier fallo de conexión o 4xx/5xx.
- En canary sin malla de tráfico no se declaran `stableService`/
  `canaryService` en el rollout: así Argo Rollouts mezcla pods estables y
  canary detrás del servicio único `saboreate` y los porcentajes de
  `setWeight` se traducen en proporción de pods que atiende tráfico.
- Cambiar la estrategia (canary <-> blue-green) reinicia la revisión al
  estado declarado en el manifiesto; para ver un despliegue, vuelve a hacer
  `kubectl argo rollouts set image ...` con la etiqueta nueva.
