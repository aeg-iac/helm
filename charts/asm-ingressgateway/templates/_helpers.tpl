{{- define "selectorLabels" -}}
app: {{ .Release.Name }}
istio: ingressgateway
{{- end }}
