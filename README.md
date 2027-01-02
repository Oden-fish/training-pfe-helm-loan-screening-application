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
- `dapr.enabled=true` にするときだけ: Dapr(`training-pfe-workshop` の `make dapr`。Ch7)
- `observability.enabled=true` にするときだけ: OpenTelemetry Operator と、共通の設定(`training-pfe-workshop` の `make observability`。Ch9)
- `rollout.enabled=true` にするときだけ: Argo Rollouts と Gateway API の plugin(`training-pfe-workshop` の `make rollouts`。Ch8)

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
| `dapr.enabled` | `false` | `true` にすると、application、status、notification に Dapr のサイドカーを入れ、Kafka と Valkey に Dapr の API で接続する(Ch7)。下の「Dapr」を参照 |
| `featureFlags.enabled` | `true` | flagd を入れ、application、notification、portal が OpenFeature でフラグを評価する(Ch7)。`false` のときは、各サービスはフラグの既定値を使う |
| `featureFlags.flags` | 3 つのフラグ | flagd のフラグの定義。環境ごとに変えるときは、`featureFlags.flags.<フラグ>.defaultVariant`(`enabled` / `disabled`)だけを上書きする |
| `observability.enabled` | `false` | `true` にすると、4 つのサービスのトレースとメトリクスを、OpenTelemetry Collector に送る(Ch9)。下の「観測」を参照 |
| `observability.instrumentation` | `observability/default` | 使う計装の設定(OpenTelemetry Operator の `Instrumentation`。`<名前空間>/<名前>`) |
| `rollout.enabled` | `false` | `true` にすると、portal を Argo Rollouts の Rollout で動かす(Ch8)。下の「リリース戦略」を参照 |
| `rollout.strategy` | `canary` | `canary`(少しずつ広げる)か `blueGreen`(確かめてから一度に切り替える) |
| `services.portal.backendUrls` | 3 つのサービス | portal が呼ぶバックエンドの URL |

すべての値は [`chart/values.yaml`](chart/values.yaml) を参照してください。リソースの名前は固定なので、1 つの名前空間に 1 つだけインストールできます。

## 起動の順序

アプリとデータサービスは同時に作られます。PostgreSQL や Kafka の準備ができるまで、`loan-application-service` と `loan-status-service` の Pod は `CreateContainerConfigError`(DB の Secret がまだ無い)になったり、何度か再起動したりします。準備ができれば自動で起動するので、問題ありません。

## Dapr

`dapr.enabled=true` にすると、次のものが変わります。

| 対象 | Kafka / Valkey に直接(既定) | Dapr を使う |
|---|---|---|
| application、status、notification の Pod | アプリのコンテナだけ | Dapr のサイドカー(`daprd`)が加わる(READY 2/2) |
| アプリに渡す接続先 | Kafka のブートストラップサーバー、Valkey の URL | 無し。Dapr の Component の名前(`loan-pubsub`、`loan-statestore`)だけ |
| Kafka と Valkey の接続先を書く場所 | 各サービスの環境変数 | Component(`templates/dapr.yaml`) |
| loan-status-service の購読 | アプリの設定(Kafka のチャンネル) | Subscription `loan-status-service-events`(CloudEvents の type で絞る規則) |
| loan-notification-service の購読 | アプリのコード(Kafka の consumer) | アプリのコード(Go SDK。`GET /dapr/subscribe` で返す) |
| サービスの切り替え方 | — | application: `SPRING_PROFILES_ACTIVE=dapr`、status: `QUARKUS_PROFILE=prod,dapr`、notification: `LOAN_MESSAGING=dapr` |

ポータルは Dapr を使いません。Component と Subscription には Argo CD の sync wave `-1` を付けています(サイドカーは起動のときに Component を読むので、先に作る)。Component を変えると、Pod のアノテーション `checksum/dapr` が変わり、Pod が作り直されます。

Kafka の consumer group は、Kafka に直接つなぐときも Dapr を使うときも、サービスの名前(Dapr の app-id)です。切り替えても、読んだ位置は引き継がれます。Valkey に保存した Hello World のデータ(呼ばれた回数など)は、Dapr の state store とキーの形式が違うので引き継がれません。

- **再試行の回数**: pub/sub の Component に `backOffMaxRetries: "3"` を指定しています(5 秒おきに 3 回)。Dapr の既定は無制限で、CloudEvents として読めないメッセージが 1 つあるだけで、そのパーティションの後続が止まるためです。
- **組み込みのシークレットストア**: アノテーション `dapr.io/disable-builtin-k8s-secret-store: "true"` で止めています。Pod にサービスアカウントのトークンを渡していない(`automountServiceAccountToken: false`)ので、有効のままだと `daprd` が起動しません。Component で `secretKeyRef` を使うときは、トークンを渡し、シークレットストアを有効にする必要があります。

## リリース戦略

`rollout.enabled=true` にすると、portal の Deployment が Rollout に替わり、新しいバージョンの Pod だけを指す Service と、自動の判定(AnalysisTemplate `loan-portal-backends`)が増えます。ほかの 3 つのサービスは変わりません(入口の HTTPRoute で振り分けられるのは portal だけのため)。

| | `canary`(既定) | `blueGreen` |
|---|---|---|
| 増える Service | `loan-portal-service-canary` | `loan-portal-service-preview` |
| 振り分け | HTTPRoute の `weight`(Gateway API の plugin が書き換える)。確認用に、ヘッダー `x-canary: true` を付けたリクエストは常に新しいバージョンに送る | Service の切り替え。`rollout.blueGreen.previewHostnames` を指定すると、切り替える前のバージョンを開く HTTPRoute を作る |
| 自動の判定 | `steps` の `analysis` | 切り替えの前(`prePromotionAnalysis`) |
| 人の確認 | 割合が 0% のときに 1 回止まる(`pause: {}`)。その後は 20%、50% で 2 分ずつ待つ | 切り替えの前に止まる(`autoPromotionEnabled: false`) |

- **Argo CD で使うとき**: コントローラーが HTTPRoute を書き換えるので、Application に `ignoreDifferences`(`weight` と、確認用のヘッダーのルール `loan-portal-canary-header`)と `ApplyOutOfSyncOnly=true` が要ります。`training-pfe-platform-gitops` の ApplicationSet に入っています。ヘッダーのルールの名前を変えるときは、そちらも変えます。
- **`setCanaryScale: { matchTrafficWeight: true }` の位置**: 割合を 1% 以上にした後に書きます。0% のときに書くと、カナリアの Pod が 0 台になり、ヘッダーのルールも消えます。
- **Pod のラベル**: Pod には chart のバージョンのラベル(`helm.sh/chart`)を付けていません。付けると、chart を更新するたびに Pod の設定が変わり、中身が同じでもカナリアが始まるためです。
- **切り替え**: Deployment から Rollout へは途切れずに替わります(Argo CD の `PruneLast`)。Rollout から Deployment に戻すときは、Service の selector が戻るまでの数秒、503 になることがあります。

## 観測

`observability.enabled=true` にすると、Pod に OpenTelemetry Operator 用のアノテーションを付けます。Operator が、Pod を作るときに、計装の部品と送り先などの環境変数を入れます。

| サービス | アノテーション(`instrumentation.opentelemetry.io/` の後) | 計装 |
|---|---|---|
| application、status | `inject-java` | 自動(Java エージェント) |
| portal | `inject-nodejs` | 自動 |
| notification | `inject-sdk` | コードに書いたもの。環境変数だけを入れる |

Operator が入っていないときは、アノテーションが付くだけで、動きは変わりません。

計装の部品をコピーする initContainer は root のイメージなので、`runAsNonRoot` のために、application と status の Pod にも UID を指定しています(アプリのイメージの UID と同じ)。

## 機能フラグ

flagd は、ConfigMap `loan-flagd` の `flags.json` を読みます。ConfigMap を変えると、kubelet がファイルを更新した後(1 分ほど)に、flagd は再起動せずに新しい値を返し、つながっているサービスにも変更を知らせます。サービスの再起動も要りません。

Argo CD で入れた環境では、ConfigMap を `kubectl` で直接書き換えても、Argo CD が元に戻します(self-heal)。環境リポジトリの values を PR で変えてください(`training-pfe-workshop` の Ch7-2)。

