
{{/*
Resources Name
*/}}
{{- define "gcp-prometheus.resourceName" -}}
{{- .Release.Name | trunc 52 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels.
The legacy `app` label is suffixed with the chart name rather than being the bare
release name: as a subchart these labels land on the Deployment's pods, and a parent
whose Service selects `app: <release>` would otherwise route traffic to them.
*/}}
{{- define "gcp-prometheus.labels" -}}
app: {{ .Release.Name }}
{{ include "gcp-prometheus.selectorLabels" . }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "gcp-prometheus.selectorLabels" -}}
app.kubernetes.io/name: {{ .Chart.Name | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/instance: {{ .Release.Name | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Pod Labels
*/}}
{{- define "gcp-prometheus.podLabels" -}}
{{ include "gcp-prometheus.labels" . }}
app.kubernetes.io/version: {{ .Values.image.tag | default .Chart.AppVersion | quote }}
{{- with .Values.podLabels }}
{{ toYaml . }}
{{- end }}
{{- end }}
