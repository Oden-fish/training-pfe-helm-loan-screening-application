# 共通のターゲット。CI(GitHub Actions と Tekton)も、このターゲットを呼ぶだけにする。
SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
.DEFAULT_GOAL := help

CHART := chart
RELEASE ?= loan
NAMESPACE ?= loan-screening
CLUSTER_NAME ?= pfe
CONTEXT := kind-$(CLUSTER_NAME)

# サービスのイメージの取得元(例: docker.io/<namespace>)。空のときは、クラスターに直接入れたイメージを使う
REGISTRY ?=
# 4 つのサービスのイメージのタグを、この値にそろえる(例: 手元で作ってクラスターに入れたイメージの dev)。
# 空のときは chart の既定のタグ(values.yaml)を使う
IMAGE_TAG ?=
SERVICES := application status notification portal
# helm に渡す追加の引数(例: HELM_ARGS="--set services.status.tag=sha-1234567")
HELM_ARGS ?=
BASE_URL ?= http://localhost:8080

# chart のバージョン。タグ v1.2.3 のコミットでは 1.2.3、それ以外では 0.0.0-sha-<短い SHA>(開発版)
GIT_TAG := $(shell git describe --tags --exact-match --match 'v[0-9]*.[0-9]*.[0-9]*' 2>/dev/null)
VERSION ?= $(if $(GIT_TAG),$(GIT_TAG:v%=%),0.0.0-sha-$(shell git rev-parse --short HEAD 2>/dev/null || echo dev))
DIST := $(CURDIR)/dist
# helm push に渡す追加の引数(例: HTTP のレジストリに push するときは --plain-http)
HELM_PUSH_ARGS ?=

# Helm。バージョンは training-pfe-workshop の versions.env に合わせる。CI でも同じバージョンを使うために bin/ に入れる
HELM_VERSION := v4.3.2
LOCALBIN := $(CURDIR)/bin
HELM := $(LOCALBIN)/helm-$(HELM_VERSION)

.PHONY: help
help: ## ターゲットの一覧を表示する
	@awk 'BEGIN {FS = ":.*##"} /^[a-zA-Z0-9_-]+:.*##/ { printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

.PHONY: lint
lint: $(HELM) ## chart をチェックする(helm lint と、テンプレートの展開)
	$(HELM) lint --strict $(CHART)
	$(HELM) template $(RELEASE) $(CHART) > /dev/null
	$(HELM) template $(RELEASE) $(CHART) -f test/external-values.yaml > /dev/null
	$(HELM) template $(RELEASE) $(CHART) --set dapr.enabled=true --set featureFlags.enabled=false > /dev/null
	$(HELM) template $(RELEASE) $(CHART) -f test/external-values.yaml --set dapr.enabled=true > /dev/null
	$(HELM) template $(RELEASE) $(CHART) --set observability.enabled=true --set dapr.enabled=true > /dev/null
	$(HELM) template $(RELEASE) $(CHART) -f test/rollout-canary-values.yaml > /dev/null
	$(HELM) template $(RELEASE) $(CHART) -f test/rollout-bluegreen-values.yaml > /dev/null

.PHONY: package
package: $(HELM) ## chart を dist/ にパッケージする(バージョンは VERSION)
	$(HELM) package $(CHART) --version $(VERSION) --app-version $(VERSION) --destination $(DIST)

.PHONY: print-version
print-version: ## このコミットの chart のバージョンを表示する。CI が環境の更新に使う
	@echo $(VERSION)

.PHONY: push
push: package ## chart を OCI レジストリに push する(例: make push REGISTRY=docker.io/<namespace>)
	@test -n "$(REGISTRY)" || { echo "REGISTRY=<push 先> を指定してください" >&2; exit 1; }
	$(HELM) push $(DIST)/loan-screening-application-$(VERSION).tgz oci://$(REGISTRY) $(HELM_PUSH_ARGS)

.PHONY: deploy-local
deploy-local: $(HELM) ## KinD のクラスターにインストールし、アプリが動くまで待つ(REGISTRY か IMAGE_TAG を指定する)
	@# chart の既定のタグはレジストリのイメージなので、取得元を指定しないと pull できない
	@test -n "$(REGISTRY)$(IMAGE_TAG)" || { \
	  echo "REGISTRY=<イメージの取得元>(例: docker.io/<namespace>)か、IMAGE_TAG=<クラスターに入れたイメージのタグ>(例: dev)を指定してください" >&2; exit 1; }
	@# 名前空間を先に作り、サービスメッシュ(Istio の ambient)に入れる
	kubectl create namespace $(NAMESPACE) --dry-run=client -o yaml | kubectl --context $(CONTEXT) apply --server-side -f -
	kubectl --context $(CONTEXT) label namespace $(NAMESPACE) istio.io/dataplane-mode=ambient --overwrite
	$(HELM) upgrade --install $(RELEASE) $(CHART) --kube-context $(CONTEXT) --namespace $(NAMESPACE) --create-namespace \
	  --set image.registry=$(REGISTRY) $(if $(IMAGE_TAG),$(foreach s,$(SERVICES),--set services.$(s).tag=$(IMAGE_TAG))) $(HELM_ARGS)
	kubectl --context $(CONTEXT) -n $(NAMESPACE) wait kafka/loan-kafka cluster.postgresql.cnpg.io/loan-postgresql --for=condition=Ready --timeout=600s
	@# 更新のときも、新しい Pod が動くまで待つ(condition=Available は古い Pod が動いていれば成り立つ)
	kubectl --context $(CONTEXT) -n $(NAMESPACE) rollout status deployment -l app.kubernetes.io/instance=$(RELEASE) --timeout=600s

.PHONY: smoke
smoke: ## ポータルからイベントを送り、status と notification に届くことを確認する
	BASE_URL=$(BASE_URL) bash test/smoke.sh

.PHONY: undeploy-local
undeploy-local: $(HELM) ## KinD のクラスターからアンインストールする(データも消える)
	$(HELM) uninstall $(RELEASE) --kube-context $(CONTEXT) --namespace $(NAMESPACE) --wait
	kubectl --context $(CONTEXT) delete namespace $(NAMESPACE)

$(HELM):
	mkdir -p $(LOCALBIN)
	os=$$(uname -s | tr '[:upper:]' '[:lower:]'); arch=$$(uname -m | sed -e 's/x86_64/amd64/' -e 's/aarch64/arm64/'); \
	  curl -fsSL "https://get.helm.sh/helm-$(HELM_VERSION)-$$os-$$arch.tar.gz" \
	  | tar -xz -C $(LOCALBIN) --strip-components=1 "$$os-$$arch/helm"
	mv $(LOCALBIN)/helm $@
