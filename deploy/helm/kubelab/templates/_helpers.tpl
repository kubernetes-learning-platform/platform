{{- define "kubelab.labels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/part-of: kubelab
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
{{- end -}}

{{- define "kubelab.selector" -}}
app.kubernetes.io/name: {{ . }}
app.kubernetes.io/part-of: kubelab
{{- end -}}

{{- define "kubelab.podSecurity" -}}
runAsNonRoot: true
runAsUser: {{ . }}
runAsGroup: {{ . }}
fsGroup: {{ . }}
fsGroupChangePolicy: OnRootMismatch
seccompProfile:
  type: RuntimeDefault
{{- end -}}

{{- define "kubelab.containerSecurity" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: {{ . }}
capabilities:
  drop: [ALL]
{{- end -}}

{{- define "kubelab.image" -}}
{{ .root.Values.registry }}/{{ .name }}:{{ required (printf "%s.tag is missing. Pass the commit SHA of the image to run." .name) .tag }}
{{- end -}}
