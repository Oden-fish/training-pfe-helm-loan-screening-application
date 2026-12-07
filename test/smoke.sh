#!/usr/bin/env bash
# デプロイしたアプリの通しの確認。
#   ポータル → loan-application-service → Kafka → loan-status-service(Valkey)/ loan-notification-service(Mailpit)
set -euo pipefail

BASE_URL="${BASE_URL:-http://localhost:8080}"
TIMEOUT="${TIMEOUT:-60}"
message="smoke-$(date +%s)-$RANDOM"

# 条件を満たすまで、1 秒おきに URL の内容を確認する
wait_for() {
  local label="$1" url="$2" deadline=$((SECONDS + TIMEOUT)) body
  while ((SECONDS < deadline)); do
    body="$(curl -fsS --max-time 20 "$url" 2>/dev/null || true)"
    if [[ "$body" == *"$message"* ]]; then
      echo "OK: $label"
      return 0
    fi
    sleep 1
  done
  echo "NG: $label(${TIMEOUT} 秒待っても $message が見つからない)" >&2
  return 1
}

page="$(curl -fsS --max-time 20 "$BASE_URL/")"
if [[ "$page" == *"接続できません"* ]]; then
  echo "NG: ポータルから接続できないバックエンドがある" >&2
  exit 1
fi
echo "OK: ポータルから 3 つのバックエンドに接続できる"

location="$(curl -fsS --max-time 20 -o /dev/null -w '%header{location}' --form-string "message=$message" "$BASE_URL/api/hello/events")"
if [[ "$location" != "/?sent=true" ]]; then
  echo "NG: イベントを送れない(Location: $location)" >&2
  exit 1
fi
echo "OK: イベントを送った($message)"

wait_for "loan-status-service がイベントを受け取った(Kafka → Valkey)" "$BASE_URL/"
wait_for "loan-notification-service がメールを送った(Kafka → Mailpit)" "$BASE_URL/mailpit/api/v1/messages"
