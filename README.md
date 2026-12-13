# training-pfe-helm-loan-screening-application

与信審査アプリ全体の Helm chart (umbrella)

4 つのサービスと、それらが使うデータサービスを、1 つの名前空間にまとめてインストールします。

```
ブラウザ ─▶ Gateway ─▶ loan-portal-service ─▶ loan-application-service ─▶ PostgreSQL
                              │                        │
                              │                        ▼ イベント
                              │                      Kafka ──▶ loan-notification-service ─▶ Mailpit
                              │                        │
                              └─▶ loan-status-service ◀┘
                                         └─▶ Valkey
```

## 前提

`training-pfe-workshop` の Ch2-1〜Ch2-3(`make platform`)で作った KinD のクラスター。chart は、次のものがクラスターに入っている前提です。

- Gateway API と、共有の `Gateway`(`gateway-system/shared`)
- CloudNativePG と Strimzi のオペレーター

`make deploy-local` は、名前空間に `istio.io/dataplane-mode=ambient` のラベルを付けて、アプリをサービスメッシュ(Istio の ambient)に入れます。

## 使い方

勉強会の参加者は、このリポジトリをクローンせずに、レジストリの chart をインストールします(`training-pfe-workshop` の Ch2-4)。ここでは、chart を変更するときの確認の手順を説明します。

このリポジトリを Dev Container で開いて実行します。`deploy-local` は、手元の chart(`chart/`)をインストールします。

```bash
make lint                                            # chart のチェック
make deploy-local REGISTRY=docker.io/<namespace>     # KinD にインストールし、すべて動くまで待つ(初回はイメージの取得で数分かかる)
make smoke                                           # ポータルからイベントを送り、status と notification に届くことを確認する
make undeploy-local                                  # アンインストール(データも消える)
```

| 開くもの | URL |
|---|---|
| ポータル | `http://localhost:8080/` |
| Mailpit(通知メールの確認) | `http://localhost:8080/mailpit/` |

イメージは、`REGISTRY` のレジストリから、chart の既定のタグ(`values.yaml` の `services.<名前>.tag`)で取得します。一部のサービスだけタグを変えるときは `HELM_ARGS` で、手元で作ってクラスターに入れたイメージ(`REGISTRY` を付けない名前)を使うときは `IMAGE_TAG` で指定します。

```bash
# status だけ別のイメージにする
make deploy-local REGISTRY=docker.io/<namespace> HELM_ARGS="--set services.status.tag=sha-xxxxxxx"
# 4 つとも、クラスターに入れた <サービス名>:dev を使う
make deploy-local IMAGE_TAG=dev
```

## サービスのイメージを更新する

chart の既定のタグは、4 つのサービスを組み合わせて動作を確認したイメージです。chart のバージョンを決めれば、サービスのイメージも決まります。

1. 各サービスの `main` の CI が push したイメージのタグ(`sha-<短い SHA>`)を、`chart/values.yaml` に書く。
2. `make deploy-local REGISTRY=...` と `make smoke` で確認し、PR にする。
3. マージすると、CI が新しいバージョン(`0.0.0-sha-<短い SHA>`)の chart を push する。

## CI とバージョン

GitHub Actions(`.github/workflows/ci.yaml`)と Tekton は、`training-pfe-platform-pipelines` のパイプラインから次のターゲットを呼びます。

| きっかけ | ターゲット | chart のバージョン | 環境リポジトリ |
|---|---|---|---|
| PR | `make lint` | push しない | 更新しない |
| `main` への push | `make lint`、`make push` | `0.0.0-sha-<短い SHA>`(開発版) | dev の `chartVersion` を書き換え、そのままマージする |
| `release/*` への push | `make lint`、`make push` | `0.0.0-sha-<短い SHA>`(開発版) | staging への PR を出す |
| タグ `v1.2.3` | `make lint`、`make push` | `1.2.3` | production への PR を出す |

環境リポジトリ(`training-pfe-loan-screening-environments`)の更新は、`make print-version` で調べたバージョンを、環境リポジトリの `make promote` で書き込みます。環境ごとのサービスのタグは、環境リポジトリに書いてあるので、chart の既定のタグ(`values.yaml`)は環境には使われません。既定のタグは、`training-pfe-workshop` の Ch2-4 のように、chart だけでインストールするときに使います。

chart は `oci://<レジストリ>/<名前空間>/loan-screening-application` に入ります。

## 主な values

| 値 | 既定値 | 内容 |
|---|---|---|
| `image.registry` | 空 | イメージの取得元。空のときは、クラスターに直接入れたイメージ(`kind load`)を使う |
| `services.<名前>.tag` | `sha-<短い SHA>` | 各サービスのイメージのタグ(`application`、`status`、`notification`、`portal`)。動作を確認した組み合わせ |
| `gateway.name` / `gateway.namespace` | `shared` / `gateway-system` | HTTPRoute を結び付ける Gateway |
| `postgresql.enabled`、`kafka.enabled`、`valkey.enabled`、`mailpit.enabled` | `true` | `false` にすると作らず、外部のものに接続する(例: `test/external-values.yaml`)。Ch5 で Crossplane に置き換えるときに使う |

すべての値は [`chart/values.yaml`](chart/values.yaml) を参照してください。リソースの名前は固定なので、1 つの名前空間に 1 つだけインストールできます。

## 起動の順序

アプリとデータサービスは同時に作られます。PostgreSQL や Kafka の準備ができるまで、`loan-application-service` と `loan-status-service` の Pod は `CreateContainerConfigError`(DB の Secret がまだ無い)になったり、何度か再起動したりします。準備ができれば自動で起動するので、問題ありません。
