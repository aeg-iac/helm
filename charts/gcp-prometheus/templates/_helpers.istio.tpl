
{{/*
Istio sidecar annotations. Call with .Values.istio:

istio:
  enabled: true
  initialDelaySeconds: 1
  runAppAsSidecar: false
  enableDNSProxy: false

Sidecar resources are managed at the pod level via .Values.resources,
not via per-sidecar annotations.
*/}}

{{- define "istioConfigs.annotations"  -}}
{{- if .enabled }}
{{- $proxyConf := include "istioConfigs.proxyConf" . | trim }}
{{- if $proxyConf }}
{{ $proxyConf }}
{{- end }}
readiness.status.sidecar.istio.io/initialDelaySeconds: {{ .initialDelaySeconds | quote }}
sidecar.istio.io/proxyMemory: "64Mi"
{{- else }}
sidecar.istio.io/inject: "false"
{{- end }}
{{- end -}}

{{- define "istioConfigs.proxyConf" -}}
{{- if or .runAppAsSidecar .enableDNSProxy }}
proxy.istio.io/config: |
  {{- if .runAppAsSidecar }}
  holdApplicationUntilProxyStarts: true
  {{- end }}
  {{- if .enableDNSProxy }}
  proxyMetadata:
    ISTIO_META_DNS_CAPTURE: "true"
    ISTIO_META_DNS_AUTO_ALLOCATE: "true"
  {{- end }}
{{- end }}
{{- end -}}
