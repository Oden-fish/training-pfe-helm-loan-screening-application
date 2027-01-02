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

{{/* Dapr の Component(state.redis)の redisHost は、スキームを付けない <ホスト>:<ポート> */}}
{{- define "loan.valkeyHost" -}}
{{ include "loan.valkeyUrl" . | trimPrefix "redis://" }}
{{- end }}

{{/* Dapr の Component の名前。アプリの既定値と合わせる */}}
{{- define "loan.daprPubsub" -}}loan-pubsub{{- end }}
{{- define "loan.daprStateStore" -}}loan-statestore{{- end }}

{{/* flagd の接続先。flagd のプロバイダー(OpenFeature)が読む環境変数。featureFlags.enabled が false のときは何も出さない */}}
{{- define "loan.flagdEnv" -}}
{{- if .Values.featureFlags.enabled }}
- name: FLAGD_HOST
  value: loan-flagd
- name: FLAGD_PORT
  value: "8013"
{{- end }}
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
引数: root、name、values(.Values.services の下)、port、live、ready(ヘルスチェックのパス)、user(UID。省略可)、env(YAML の文字列)、
dapr(true のとき、dapr.enabled なら Dapr のサイドカーを入れる。省略可)、
instrumentation(トレースの計装の種類。java、nodejs、sdk(環境変数だけ)。observability.enabled のときに使う)、
rollout(Argo Rollouts の strategy の YAML の文字列。あるときは Deployment の代わりに Rollout を作る。省略可)
*/}}
{{- define "loan.service" -}}
{{- if .rollout }}
apiVersion: argoproj.io/v1alpha1
kind: Rollout
{{- else }}
apiVersion: apps/v1
kind: Deployment
{{- end }}
metadata:
  name: {{ .name }}
  labels:
    {{- include "loan.labels" . | nindent 4 }}
  annotations:
    # Deployment と Rollout を切り替えたとき、Argo CD は、新しいほうの準備ができてから古いほうを消す
    argocd.argoproj.io/sync-options: PruneLast=true
spec:
  replicas: {{ .values.replicas }}
  {{- with .rollout }}
  # 残しておく古いバージョン(ReplicaSet)の数
  revisionHistoryLimit: 2
  strategy:
    {{- . | nindent 4 }}
  {{- end }}
  selector:
    matchLabels:
      {{- include "loan.selectorLabels" . | nindent 6 }}
  template:
    metadata:
      labels:
        {{- /* chart のバージョン(helm.sh/chart)は入れない。入れると、chart を更新するたびに、中身が同じでも Pod が作り直される */}}
        {{- include "loan.selectorLabels" . | nindent 8 }}
        app.kubernetes.io/part-of: loan-screening-application
      {{- $dapr := and .dapr .root.Values.dapr.enabled }}
      {{- $instrumentation := and .instrumentation .root.Values.observability.enabled }}
      {{- if or $dapr $instrumentation }}
      annotations:
      {{- end }}
      {{- if $instrumentation }}
        # OpenTelemetry Operator が、計装の部品と、送り先などの環境変数を Pod に入れる
        instrumentation.opentelemetry.io/inject-{{ .instrumentation }}: {{ .root.Values.observability.instrumentation | quote }}
      {{- end }}
      {{- if $dapr }}
        # Dapr のサイドカー(daprd)を入れる。app-id は Dapr の中でのサービスの名前(Kafka の consumer group にもなる)
        dapr.io/enabled: "true"
        dapr.io/app-id: {{ .name }}
        dapr.io/app-port: {{ .port | quote }}
        dapr.io/sidecar-cpu-request: {{ .root.Values.dapr.sidecar.cpuRequest | quote }}
        dapr.io/sidecar-memory-request: {{ .root.Values.dapr.sidecar.memoryRequest | quote }}
        dapr.io/sidecar-memory-limit: {{ .root.Values.dapr.sidecar.memoryLimit | quote }}
        # 組み込みの Kubernetes シークレットストアを使わない。Component は secretKeyRef を使っておらず、
        # Pod にサービスアカウントのトークンを渡さない(automountServiceAccountToken: false)ため、有効のままだと daprd が起動しない
        dapr.io/disable-builtin-k8s-secret-store: "true"
        # サイドカーは起動のときに Component を読む。Component を変えたら Pod を作り直す
        checksum/dapr: {{ include (print .root.Template.BasePath "/dapr.yaml") .root | sha256sum }}
      {{- end }}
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
          # 起動が終わるまで(最大 5 分)は、liveness のチェックを始めない。計装(Ch9)を入れた Java は、
          # CPU に余裕がないと起動に 2 分以上かかる
          startupProbe:
            httpGet: { path: {{ .live }}, port: http }
            periodSeconds: 3
            failureThreshold: 100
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
