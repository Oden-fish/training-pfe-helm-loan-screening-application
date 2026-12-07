{{/* 共通のラベル。引数: root、name */}}
{{- define "loan.labels" -}}
{{ include "loan.selectorLabels" . }}
app.kubernetes.io/part-of: loan-screening-application
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .root.Chart.Name .root.Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "loan.selectorLabels" -}}
app.kubernetes.io/name: {{ .name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
{{- end }}

{{/* PostgreSQL の接続情報が入った Secret の名前。CNPG は <Cluster の名前>-app という Secret を作る */}}
{{- define "loan.postgresqlSecret" -}}
{{- if .Values.postgresql.enabled -}}
loan-postgresql-app
{{- else -}}
{{ required "postgresql.enabled が false のときは postgresql.existingSecret を指定してください" .Values.postgresql.existingSecret }}
{{- end -}}
{{- end }}

{{/* Strimzi は <Kafka の名前>-kafka-bootstrap という Service を作る */}}
{{- define "loan.kafkaBootstrapServers" -}}
{{- if .Values.kafka.enabled -}}
loan-kafka-kafka-bootstrap:9092
{{- else -}}
{{ required "kafka.enabled が false のときは kafka.bootstrapServers を指定してください" .Values.kafka.bootstrapServers }}
{{- end -}}
{{- end }}

{{- define "loan.valkeyUrl" -}}
{{- if .Values.valkey.enabled -}}
redis://loan-valkey:6379
{{- else -}}
{{ required "valkey.enabled が false のときは valkey.url を指定してください" .Values.valkey.url }}
{{- end -}}
{{- end }}

{{- define "loan.smtpAddr" -}}
{{- if .Values.mailpit.enabled -}}
loan-mailpit:1025
{{- else -}}
{{ required "mailpit.enabled が false のときは mailpit.smtpAddr を指定してください" .Values.mailpit.smtpAddr }}
{{- end -}}
{{- end }}

{{/*
サービス 1 つ分の Deployment と Service。
引数: root、name、values(.Values.services の下)、port、live、ready(ヘルスチェックのパス)、user(UID。省略可)、env(YAML の文字列)
*/}}
{{- define "loan.service" -}}
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ .name }}
  labels:
    {{- include "loan.labels" . | nindent 4 }}
spec:
  replicas: {{ .values.replicas }}
  selector:
    matchLabels:
      {{- include "loan.selectorLabels" . | nindent 6 }}
  template:
    metadata:
      labels:
        {{- include "loan.labels" . | nindent 8 }}
    spec:
      automountServiceAccountToken: false
      # Kubernetes が Service ごとに渡す環境変数(<名前>_PORT など)を使わない。アプリの設定と混ざらないようにするため
      enableServiceLinks: false
      securityContext:
        runAsNonRoot: true
        {{- with .user }}
        runAsUser: {{ . }}
        {{- end }}
        seccompProfile:
          type: RuntimeDefault
      containers:
        - name: app
          image: {{ with .root.Values.image.registry }}{{ . }}/{{ end }}{{ .name }}:{{ .values.tag }}
          imagePullPolicy: {{ .root.Values.image.pullPolicy }}
          ports:
            - name: http
              containerPort: {{ .port }}
          {{- with .env }}
          env:
            {{- . | nindent 12 }}
          {{- end }}
          # 起動が終わるまで(最大 3 分)は、liveness のチェックを始めない
          startupProbe:
            httpGet: { path: {{ .live }}, port: http }
            periodSeconds: 3
            failureThreshold: 60
          livenessProbe:
            httpGet: { path: {{ .live }}, port: http }
            timeoutSeconds: 3
          readinessProbe:
            httpGet: { path: {{ .ready }}, port: http }
            periodSeconds: 5
            timeoutSeconds: 3
          resources:
            {{- toYaml .values.resources | nindent 12 }}
          securityContext:
            allowPrivilegeEscalation: false
            capabilities:
              drop: [ALL]
---
apiVersion: v1
kind: Service
metadata:
  name: {{ .name }}
  labels:
    {{- include "loan.labels" . | nindent 4 }}
spec:
  selector:
    {{- include "loan.selectorLabels" . | nindent 4 }}
  ports:
    - name: http
      port: 80
      targetPort: http
{{- end }}
