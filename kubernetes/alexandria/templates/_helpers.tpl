{{- define "alexandria.secretName" -}}
{{- required "existingSecret is required: create a Secret with keys postgres-password and grafana-admin-password (see kubernetes/README.md)" .Values.existingSecret -}}
{{- end -}}

{{/* image reference: repo:tag[@digest] */}}
{{- define "alexandria.image" -}}
{{- if .digest -}}{{ .repository }}:{{ .tag }}@{{ .digest }}{{- else -}}{{ .repository }}:{{ .tag }}{{- end -}}
{{- end -}}

{{- define "alexandria.labels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/part-of: alexandria
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
{{- end -}}

{{- define "alexandria.selector" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end -}}

{{- define "alexandria.podSecurity" -}}
automountServiceAccountToken: false
{{- with .root.Values.imagePullSecrets }}
imagePullSecrets: {{ toYaml . | nindent 2 }}
{{- end }}
securityContext:
  runAsNonRoot: true
  runAsUser: {{ .user | default .root.Values.podSecurity.runAsUser }}
  runAsGroup: {{ .user | default .root.Values.podSecurity.runAsUser }}
  fsGroup: {{ .fsGroup | default .root.Values.podSecurity.fsGroup }}
  seccompProfile: {type: RuntimeDefault}
{{- end -}}

{{- define "alexandria.containerSecurity" -}}
securityContext:
  allowPrivilegeEscalation: false
  privileged: false
  readOnlyRootFilesystem: {{ if hasKey . "readOnly" }}{{ .readOnly }}{{ else }}true{{ end }}
  capabilities: {drop: [ALL]}
{{- end -}}

{{- define "alexandria.springEnv" -}}
- {name: SPRING_CLOUD_CONFIG_URI, value: "http://config-server:8080"}
- {name: SPRING_PROFILES_ACTIVE, value: config-server}
- {name: JAVA_TOOL_OPTIONS, value: {{ .Values.jvmOptions | quote }}}
- name: POSTGRES_PASSWORD
  valueFrom: {secretKeyRef: {name: {{ include "alexandria.secretName" . }}, key: postgres-password}}
{{- end -}}

{{- define "alexandria.dataVolumeName" -}}
{{ .Values.persistence.alexandriadata.existingClaim | default "alexandriadata" }}
{{- end -}}

{{/* Ordering: the apps fail fast (exit 1) when config-server is not reachable at start. Needs bash (/dev/tcp). */}}
{{- define "alexandria.waitForConfigServer" -}}
- name: wait-for-config-server
  image: {{ .image }}
  command: [bash, -c]
  args:
    - 'until (exec 3<>/dev/tcp/config-server/8080) 2>/dev/null; do echo waiting for config-server; sleep 3; done'
  securityContext:
    allowPrivilegeEscalation: false
    privileged: false
    readOnlyRootFilesystem: true
    capabilities: {drop: [ALL]}
  resources:
    requests: {cpu: 5m, memory: 16Mi}
    limits: {memory: 64Mi}
{{- end -}}

{{/* SFTPGo user import: key auth only. Fails when no public key is given. */}}
{{- define "alexandria.sftpUsers" -}}
{{- $keys := .Values.sftp.authorizedKeys -}}
{{- if not $keys }}{{ fail "sftp.authorizedKeys is required: at least one SSH public key (e.g. the contents of id_ed25519.pub)" }}{{ end -}}
{{- dict "users" (list (dict "username" "alexandria" "status" 1 "home_dir" "/alexandriadata" "permissions" (dict "/" (list "*")) "public_keys" $keys)) | toJson -}}
{{- end -}}
