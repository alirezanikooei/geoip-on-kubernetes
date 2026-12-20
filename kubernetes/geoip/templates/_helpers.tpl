{{- define "geoip.labels" -}}
app.kubernetes.io/name: geoip-api
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "geoip.container" -}}
image: "{{ .Values.image.repository }}@{{ .Values.image.digest }}"
imagePullPolicy: IfNotPresent
securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  runAsNonRoot: true
  runAsUser: 65532
  runAsGroup: 65532
  capabilities:
    drop: ["ALL"]
  seccompProfile:
    type: RuntimeDefault
resources:
  {{- toYaml .Values.resources | nindent 2 }}
volumeMounts:
  - name: ca
    mountPath: /etc/postgresql
    readOnly: true
{{- end }}

{{- define "geoip.connection" -}}
- name: PGHOST
  value: "{{ .Values.database.cluster }}-rw.{{ .Values.database.namespace }}.svc.cluster.local"
- name: PGDATABASE
  value: {{ .Values.database.name | quote }}
- name: PGSSLMODE
  value: verify-full
- name: PGSSLROOTCERT
  value: /etc/postgresql/ca.crt
{{- end }}
