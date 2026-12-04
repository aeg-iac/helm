# hpa-scaling-cronjob

Adjusts an existing HorizontalPodAutoscaler's `minReplicas` and `maxReplicas` on a
time-of-day schedule, so a workload can hold a higher floor during business hours and
drop back overnight.

A CronJob runs on `cronSchedule`. Each run has two steps:

1. An init container runs a generated Python script, passed inline via `python3 -c`, that
   picks the `scalingParameters` entry matching the current time and writes a patch file
   to a shared `emptyDir`. The script performs no API calls.
2. The main container runs `kubectl patch hpa <hpaName> --patch-file ...`, which applies
   that patch.

The HPA keeps making its own scaling decisions between runs. This chart only moves the
bounds it works within; it never sets `replicas` directly.

## How to use

```yaml
# myvalue.yaml
hpaName: my-app
cronSchedule: "0/15 * * * *"

scalingParameters:
- time: "00:00"
  minReplicas: 2
  maxReplicas: 5
- time: "08:00"
  minReplicas: 4
  maxReplicas: 10
- time: "18:00"
  minReplicas: 2
  maxReplicas: 5
```

```sh
#TODO

helm template -n my-namespace my-app-hpa-scaling mdsd-iac/hpa-scaling-cronjob -f myvalue.yaml

helm upgrade -i -n my-namespace my-app-hpa-scaling mdsd-iac/hpa-scaling-cronjob -f myvalue.yaml
```

**Prerequisite**

The HPA named by `hpaName` must already exist in the release namespace. This chart does
not create it. The Role is scoped to that one HPA by name, so `hpaName` is required and
rendering fails without it.

## Scaling schedule

`scalingParameters` is a list of breakpoints. Each entry applies from its `time` until
the next entry's `time`.

- **Times are in `timeZone`**, which defaults to UTC. Set it to an IANA name such as
  `Asia/Tokyo` to use local time; it applies to both `cronSchedule` and the breakpoints.
- **Entries must be ordered ascending by `time`, with no duplicates.** Rendering fails
  with an explicit error otherwise, because the script would silently select the wrong
  window.
- **The schedule wraps.** Times before the first breakpoint use the *last* entry. Given
  breakpoints at `08:00` and `18:00`, a run at `03:00` uses the `18:00` entry.
- `minReplicas` must not exceed `maxReplicas` in any entry; this is checked at render
  time rather than failing later against the API server.
- `cronSchedule` sets how often the patch is reapplied, and therefore the worst-case lag
  after a breakpoint. It does not need to align with the breakpoints. The 15-minute
  default means a breakpoint takes effect within 15 minutes.

Scaling is only as granular as the schedule, so a breakpoint at `08:00` with a
`0/15 * * * *` schedule takes effect somewhere in `08:00`–`08:15`.

## Values

| Key | Default | Description |
| --- | --- | --- |
| `hpaName` | `""` | **Required.** Name of the HPA to patch. Must exist in the release namespace. |
| `cronSchedule` | `"0/15 * * * *"` | How often the HPA is reconciled against `scalingParameters`. |
| `timeZone` | `""` | IANA time zone for `cronSchedule` and `scalingParameters`. Empty means UTC. |
| `scalingParameters` | 3 breakpoints | Time-of-day breakpoints. See [Scaling schedule](#scaling-schedule). |
| `successfulJobsHistoryLimit` | `2` | Successful finished Jobs to retain. |
| `failedJobsHistoryLimit` | `3` | Failed finished Jobs to retain. |
| `backoffLimit` | `2` | Retries before a Job is marked failed. |
| `startingDeadlineSeconds` | `120` | Deadline for starting a missed schedule. |
| `ttlSecondsAfterFinished` | `3600` | Delete finished Jobs after this long. `null` disables cleanup. |
| `imageKubectl.repository` | `registry.k8s.io/kubectl` | Image that applies the patch. |
| `imageKubectl.tag` | `v1.32.13` | Confirm tags via [explore.ggcr.dev](https://explore.ggcr.dev/?repo=registry.k8s.io%2Fkubectl). |
| `imageKubectl.pullPolicy` | `IfNotPresent` | |
| `imageKubectl.digest` | `null` | Optional `sha256:...`. Takes precedence over `tag`. |
| `imagePython.repository` | `mirror.gcr.io/library/python` | Image that computes the patch. |
| `imagePython.tag` | `3.13-slim` | |
| `imagePython.pullPolicy` | `IfNotPresent` | |
| `imagePython.digest` | `null` | Optional `sha256:...`. Takes precedence over `tag`. |
| `resources` | 50m/128Mi limits | Applied to both containers. |
| `createServiceAccount` | `true` | Create the ServiceAccount. See [Service Account](#service-account). |
| `imagePullSecrets` | `[]` | Pull secrets for the CronJob pod. |
| `podAnnotations` | `{}` | Extra pod annotations. |
| `podLabels` | `{}` | Extra pod labels. |

`startingDeadlineSeconds` is set because `concurrencyPolicy` is `Forbid`: without a
deadline, a CronJob that misses more than 100 schedules stops scheduling permanently.

## Use it as a subchart

Resource names and the ServiceAccount name come from named templates. Helm's template
namespace is global, so a parent chart can redefine them.

**Resource Naming**

By default all resources use `.Release.Name`, truncated to 52 characters — the limit for
CronJob names, since the controller appends suffixes when creating Jobs and pods. To
override:

```gotemplate
{{- define "hpa-scaling-cronjob.resourceName" -}}
{{- .Release.Name | trunc 32 | trimSuffix "-" }}-hpa-autoscaler
{{- end }}
```

Keep the result within 52 characters, including whatever suffix you add.

**Labels and Service selectors**

As a subchart, these labels land on the CronJob's pods alongside the parent's own
workloads, so a parent Service can select them by accident. The chart avoids the common
cases: `app` is `<release>-<chart>` rather than the bare release name,
`app.kubernetes.io/name` is the chart name, and every resource carries
`app.kubernetes.io/component: hpa-scaler`.

One case it cannot avoid: a Service selecting on `app.kubernetes.io/instance: <release>`
alone will match these pods, because they really are part of the release. That selector is
too broad to be safe in any multi-workload release. Add `app.kubernetes.io/name` or
`app.kubernetes.io/component` to the parent's selector. Since selectors on an existing
Deployment or Service are immutable, check this before adding the subchart to a live
release rather than after.

**Service Account**

To reuse an existing ServiceAccount, set `hpa-scaling-cronjob.createServiceAccount` to
`false` and override the name:

```gotemplate
{{- define "hpa-scaling-cronjob.serviceAccountName" -}}
your-service-account-name
{{- end }}
```

With `createServiceAccount: false` and no override, the RoleBinding still targets a
ServiceAccount named after the release. If nothing else creates it, the CronJob's pods
will fail to start, so either override the name or create the account yourself.

**HPA Resource Name**

Set `hpaName` in values, or override the helper if the name has to be computed:

```gotemplate
{{- define "hpa-scaling-cronjob.hpaName" -}}
your-hpa-resource-name
{{- end }}
```

## Release

## 1.2608.0

Breaking changes; review values before upgrading.

* Rename `image` to `imageKubectl` and `pythonImage` to `imagePython`
* Rename `<image>.digests` to `<image>.digest`. It now replaces the tag instead of being
  appended to it, so a pinned digest is no longer paired with a misleading tag
* Remove `serviceAccount.name`; override the `hpa-scaling-cronjob.serviceAccountName`
  helper instead, and use the new `createServiceAccount` to skip creating the account
* Remove unused `application`, `probes`, `nodeSelector`, `tolerations`, and `affinity`
  values
* Fix `schedule` being rendered unquoted, which broke any schedule starting with `*`
  or `@`
* Scope the Role to `hpaName` via `resourceNames`, and drop the `list`, `watch`, and
  `update` verbs. `resourceNames` cannot restrict collection verbs, so `list` and `watch`
  granted nothing
* Fail rendering when `scalingParameters` is unordered, contains duplicate times, or has
  `minReplicas` above `maxReplicas`
* Add `timeZone`, `startingDeadlineSeconds`, `ttlSecondsAfterFinished`, and configurable
  `resources`
* Pin `imagePython.tag` to `3.13-slim` instead of the floating `3-slim`
* Add `seccompProfile: RuntimeDefault`, and mount the patch file read-only
* Drop the ConfigMap; the init script is now passed inline via `python3 -c`, so the chart
  renders four resources instead of five and the script can no longer drift from the
  CronJob that runs it
* Truncate resource names at 52 characters to respect the CronJob name limit
* Use conventional `app.kubernetes.io/*` labels, which also fixes label values
  overflowing 63 characters for long release names. `app.kubernetes.io/name` is now the
  chart name rather than the release name, and a new `app.kubernetes.io/component:
  hpa-scaler` distinguishes these resources from a parent's own workloads

## 1.2604.0

* Init
