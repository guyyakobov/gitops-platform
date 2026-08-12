{{- define "common.hpa" -}}
{{- $common := .Values.common | default (dict) }}
{{- $hpa := .Values.hpa | default (dict) }}
{{- $hpaAnnotations := mergeOverwrite (deepCopy (default (dict) $common.annotations)) (default (dict) .Values.hpaAnnotations) }}
{{- $scaleTargetRef := $hpa.scaleTargetRef | default (dict) }}
{{- $hpaEnabled := dig "enabled" false $hpa }}
{{- if $hpaEnabled }}
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: {{ include "common.fullname" . }}
  labels:
    {{- include "common.labels" . | nindent 4 }}
  {{- with $hpaAnnotations }}
  annotations:
    {{- include "common.renderStringMap" . | nindent 4 }}
  {{- end }}
spec:
  scaleTargetRef:
    apiVersion: {{ $scaleTargetRef.apiVersion | default "apps/v1" }}
    kind: {{ $scaleTargetRef.kind | default "Deployment" }}
    name: {{ $scaleTargetRef.name | default (include "common.fullname" .) }}
  minReplicas: {{ $hpa.minReplicas | default 1 }}
  maxReplicas: {{ required "hpa.maxReplicas is required when hpa.enabled is true" $hpa.maxReplicas }}
  {{- with $hpa.metrics }}
  metrics:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with $hpa.behavior }}
  behavior:
    {{- toYaml . | nindent 4 }}
  {{- end }}
{{- end }}
{{- end }}
