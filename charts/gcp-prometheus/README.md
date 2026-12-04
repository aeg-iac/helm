# gcp-prometheus

Deploys the [GCP Managed Prometheus](https://cloud.google.com/stackdriver/docs/managed-prometheus/query-api-ui)
frontend as a Kubernetes Deployment, exposing a headless Service on port 9090 so it can
be queried from within the cluster.

The frontend proxies PromQL queries to Google Cloud Managed Prometheus (GMP) on behalf of
tools such as Grafana. It does not scrape or store metrics; it only translates PromQL to
the GMP query API.

## How to use

```yaml
# myvalues.yaml
projectId: my-gcp-project
```

```sh
helm repo add aeg-iac https://aeg-iac.github.io/helm/

helm template -n gmp-public my-release aeg-iac/gcp-prometheus -f myvalues.yaml

helm upgrade -i -n gmp-public my-release aeg-iac/gcp-prometheus -f myvalues.yaml
```

`projectId` is the only required value. The chart creates the namespace when
`namespace.create: true` (the default) — deploy with `--create-namespace` only if you
disabled that flag.

## Values

| Key | Default | Description |
| --- | --- | --- |
| `projectId` | `""` | **Required.** GCP project ID that owns the Managed Prometheus workspace. |
| `namespace.create` | `true` | Create the release namespace as part of the chart. |
| `namespace.labels` | `{}` | Extra labels applied to the Namespace (e.g. Istio revision label). |
| `serviceAccountName` | `default` | ServiceAccount name used by the Deployment pod. |
| `image.repository` | `gke.gcr.io/prometheus-engine/frontend` | Frontend image repository. |
| `image.tag` | `v0.19.0-gke.2` | Image tag. |
| `image.digest` | *(pinned sha256)* | Optional `sha256:...` digest. When set, appended to the image reference for immutable pulls. |
| `image.pullPolicy` | `IfNotPresent` | Image pull policy. |
| `replicas` | `2` | Number of replicas. Ignored when `autoscaling.enabled: true`. |
| `autoscaling.enabled` | `false` | Enable HorizontalPodAutoscaler. |
| `autoscaling.minReplicas` | `2` | HPA minimum replica count. |
| `autoscaling.maxReplicas` | `10` | HPA maximum replica count. |
| `autoscaling.targetCPUUtilizationPercentage` | `80` | HPA CPU utilization target. |
| `resources.limits.cpu` | `500m` | Pod-level CPU limit (shared across app container and Istio sidecar). |
| `resources.limits.memory` | `1Gi` | Pod-level memory limit. |
| `resources.requests.cpu` | `100m` | Pod-level CPU request. |
| `resources.requests.memory` | `192Mi` | Pod-level memory request. |
| `podLabels` | `{}` | Extra labels added to every pod. |
| `strategy` | RollingUpdate | Deployment update strategy. |
| `affinity` | `{}` | Pod affinity rules. |
| `tolerations` | `[]` | Pod tolerations. |
| `nodeSelector` | `{}` | Node selector for the pod. |
| `topologySpreadConstraints` | `[]` | Pod topology spread constraints. |
| `istio.enabled` | `true` | Inject Istio sidecar. When `false`, adds `sidecar.istio.io/inject: "false"`. |
| `istio.initialDelaySeconds` | `1` | `readiness.status.sidecar.istio.io/initialDelaySeconds` annotation value. |
| `istio.runAppAsSidecar` | `false` | Set `holdApplicationUntilProxyStarts: true` in the proxy config. |
| `istio.enableDNSProxy` | `false` | Enable Istio DNS proxy via `ISTIO_META_DNS_CAPTURE`. |

## Namespace

The chart can create the target namespace by setting `namespace.create: true`. Use
`namespace.labels` to attach labels at creation time, for example an Istio revision label:

```yaml
namespace:
  create: true
  labels:
    istio.io/rev: "asm-managed-stable"
```

The Namespace resource renders with `argocd.argoproj.io/sync-wave: "0"` so ArgoCD
creates it before any workload resources (wave `"1"`).

## Autoscaling

With `autoscaling.enabled: true` a `HorizontalPodAutoscaler` is created and the
`replicas` field on the Deployment is omitted (so the HPA owns the replica count):

```yaml
autoscaling:
  enabled: true
  minReplicas: 2
  maxReplicas: 10
  targetCPUUtilizationPercentage: 80
```

## Resources

`resources` is applied at the **pod level**, covering the app container and the Istio
sidecar together. Per-sidecar resource annotations are explicitly cleared so that Istio
does not apply its own defaults on top of the pod budget:

```yaml
resources:
  limits:
    cpu: 500m
    memory: 1Gi
  requests:
    cpu: 100m
    memory: 192Mi
```

## Istio

When `istio.enabled: true` (the default), the chart sets the readiness delay annotation
and clears Istio's per-sidecar resource defaults so the pod-level `resources` budget is
the single source of truth:

```yaml
istio:
  enabled: true
  initialDelaySeconds: 1
```

Set `istio.enabled: false` to suppress sidecar injection entirely.

## Use it as a subchart

Resource names come from the `gcp-prometheus.resourceName` named template. Helm's
template namespace is global, so a parent chart can redefine it:

```gotemplate
{{- define "gcp-prometheus.resourceName" -}}
{{- .Release.Name | trunc 40 | trimSuffix "-" }}-prom-frontend
{{- end }}
```

Keep the result within 52 characters (the CronJob controller appends suffixes; the same
limit applies here for consistency).

The `app` label is `<release>-gcp-prometheus` rather than the bare release name, so a
parent Service selecting `app: <release>` will not accidentally route traffic to these
pods.

## Security

All containers run with:

- `runAsNonRoot: true`, `runAsUser: 1000`, `runAsGroup: 1000`
- `allowPrivilegeEscalation: false`
- `capabilities.drop: [ALL]`
- `readOnlyRootFilesystem: true`
- `seccompProfile: RuntimeDefault` (pod-level)
- `automountServiceAccountToken: true`

## Release

### 1.2608.0

* Init
