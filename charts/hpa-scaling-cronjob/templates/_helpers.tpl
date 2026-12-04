
{{/*
Resources Name
*/}}
{{- define "hpa-scaling-cronjob.resourceName" -}}
{{- .Release.Name | trunc 52 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels.
The legacy `app` label is suffixed with the chart name rather than being the bare
release name: as a subchart these labels land on the CronJob's pods, and a parent
whose Service selects `app: <release>` would otherwise route traffic to them.
*/}}
{{- define "hpa-scaling-cronjob.labels" -}}
app: {{ printf "%s-%s" .Release.Name .Chart.Name | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/component: hpa-scaler
{{ include "hpa-scaling-cronjob.selectorLabels" . }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "hpa-scaling-cronjob.selectorLabels" -}}
app.kubernetes.io/name: {{ .Chart.Name | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/instance: {{ .Release.Name | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Pod Labels
*/}}
{{- define "hpa-scaling-cronjob.podLabels" -}}
{{ include "hpa-scaling-cronjob.labels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | default .Chart.Version | quote }}
{{- with .Values.podLabels }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{- define "hpa-scaling-cronjob.serviceAccountName" -}}
{{ include "hpa-scaling-cronjob.resourceName" . }}
{{- end }}

{{- define "hpa-scaling-cronjob.hpaName" -}}
{{ required ".Values.hpaName is required" .Values.hpaName }}
{{- end }}

{{/*
Image reference. Call with an image map, e.g.
  include "hpa-scaling-cronjob.image" .Values.imageKubectl
A digest, when set, replaces the tag rather than being appended to it.
*/}}
{{- define "hpa-scaling-cronjob.image" -}}
{{- if .digest -}}
{{ .repository }}@{{ .digest }}
{{- else -}}
{{ .repository }}:{{ required "image tag is required when no digest is set" .tag }}
{{- end -}}
{{- end }}

{{/*
Fail rendering on scalingParameters that the init script would otherwise
misread: times must ascend strictly (the script walks the list in reverse and
takes the first entry at or before now), and each window needs
minReplicas <= maxReplicas or the API server rejects the patch at runtime.
*/}}
{{- define "hpa-scaling-cronjob.validateScalingParameters" -}}
{{- $previous := -1 -}}
{{- range $index, $entry := .Values.scalingParameters -}}
{{- $parts := splitList ":" $entry.time -}}
{{- $minutes := add (mul (atoi (index $parts 0)) 60) (atoi (index $parts 1)) -}}
{{- if le (int $minutes) (int $previous) -}}
{{- fail (printf "scalingParameters must be ordered ascending by time with no duplicates: entry %d (%s) is not later than the entry before it" $index $entry.time) -}}
{{- end -}}
{{- if gt (int $entry.minReplicas) (int $entry.maxReplicas) -}}
{{- fail (printf "scalingParameters[%d] (%s) has minReplicas %d greater than maxReplicas %d" $index $entry.time (int $entry.minReplicas) (int $entry.maxReplicas)) -}}
{{- end -}}
{{- $previous = $minutes -}}
{{- end -}}
{{- end }}
