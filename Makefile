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
# helm に渡す追加の引数(例: HELM_ARGS="--set services.status.tag=sha-1234567")
HELM_ARGS ?=
BASE_URL ?= http://localhost:8080

.PHONY: help
help: ## ターゲットの一覧を表示する
	@awk 'BEGIN {FS = ":.*##"} /^[a-zA-Z0-9_-]+:.*##/ { printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

.PHONY: lint
lint: ## chart をチェックする(helm lint と、テンプレートの展開)
	helm lint --strict $(CHART)
	helm template $(RELEASE) $(CHART) > /dev/null
	helm template $(RELEASE) $(CHART) -f test/external-values.yaml > /dev/null

.PHONY: deploy-local
deploy-local: ## KinD のクラスターにインストールし、アプリが動くまで待つ
	helm upgrade --install $(RELEASE) $(CHART) --kube-context $(CONTEXT) --namespace $(NAMESPACE) --create-namespace \
	  --set image.registry=$(REGISTRY) $(HELM_ARGS)
	kubectl --context $(CONTEXT) -n $(NAMESPACE) wait kafka/loan-kafka cluster.postgresql.cnpg.io/loan-postgresql --for=condition=Ready --timeout=600s
	kubectl --context $(CONTEXT) -n $(NAMESPACE) wait deployment --all --for=condition=Available --timeout=600s

.PHONY: smoke
smoke: ## ポータルからイベントを送り、status と notification に届くことを確認する
	BASE_URL=$(BASE_URL) bash test/smoke.sh

.PHONY: undeploy-local
undeploy-local: ## KinD のクラスターからアンインストールする(データも消える)
	helm uninstall $(RELEASE) --kube-context $(CONTEXT) --namespace $(NAMESPACE) --wait
	kubectl --context $(CONTEXT) delete namespace $(NAMESPACE)
