#!/bin/bash
set -e

SECRETS_FILE="/data/secrets"
PROXY_SECRET="/data/proxy-secret"
PROXY_CONFIG="/data/proxy-multi.conf"
PORT="${MTPROXY_PORT:-443}"
STATS_PORT="${MTPROXY_STATS_PORT:-2398}"
WORKERS="${MTPROXY_WORKERS:-2}"
EXTERNAL_IP="${MTPROXY_EXTERNAL_IP:-}"

download_with_retry() {
  local url="$1" dest="$2" attempt=0
  while [ $attempt -lt 10 ]; do
    if curl -sf "$url" -o "$dest" && [ -s "$dest" ]; then
      return 0
    fi
    attempt=$((attempt + 1))
    echo "[mtproxy] Download failed ($url), retry $attempt/10..."
    sleep 3
  done
  echo "[mtproxy] ERROR: could not download $url after 10 attempts"
  return 1
}

download_configs() {
  if [ ! -f "$PROXY_SECRET" ] || [ -n "$(find "$PROXY_SECRET" -mmin +1440 2>/dev/null)" ]; then
    echo "[mtproxy] Downloading proxy-secret..."
    download_with_retry https://core.telegram.org/getProxySecret "$PROXY_SECRET"
  fi
  if [ ! -f "$PROXY_CONFIG" ] || [ -n "$(find "$PROXY_CONFIG" -mmin +1440 2>/dev/null)" ]; then
    echo "[mtproxy] Downloading proxy-config..."
    download_with_retry https://core.telegram.org/getProxyConfig "$PROXY_CONFIG"
  fi
}

build_secret_args() {
  local args=""
  if [ -f "$SECRETS_FILE" ]; then
    while IFS= read -r line; do
      secret=$(echo "$line" | tr -d '[:space:]')
      [ -z "$secret" ] && continue
      [[ "$secret" == \#* ]] && continue
      args="$args -S $secret"
    done < "$SECRETS_FILE"
  fi
  echo "$args"
}

get_internal_ip() {
  hostname -I | awk '{print $1}'
}

download_configs

while true; do
  SECRET_ARGS=$(build_secret_args)

  if [ -z "$SECRET_ARGS" ]; then
    echo "[mtproxy] No secrets found in $SECRETS_FILE. Waiting..."
    sleep 5
    continue
  fi

  INTERNAL_IP=$(get_internal_ip)
  COUNT=$(echo "$SECRET_ARGS" | grep -o '\-S' | wc -l)
  echo "[mtproxy] Starting with $COUNT secret(s) on ${INTERNAL_IP}:${PORT}"

  TAG_ARG=""
  [ -n "$MTPROXY_TAG" ] && TAG_ARG="--proxy-tag $MTPROXY_TAG"

  NAT_ARG=""
  if [ -n "$EXTERNAL_IP" ]; then
    echo "[mtproxy] NAT: ${INTERNAL_IP}:${EXTERNAL_IP}"
    NAT_ARG="--nat-info ${INTERNAL_IP}:${EXTERNAL_IP}"
  fi

  mtproto-proxy \
    -u nobody \
    -p "$STATS_PORT" \
    -H "$PORT" \
    -M "$WORKERS" \
    --aes-pwd "$PROXY_SECRET" \
    "$PROXY_CONFIG" \
    $SECRET_ARGS \
    $TAG_ARG \
    $NAT_ARG &

  PROXY_PID=$!
  CHECKSUM=$(md5sum "$SECRETS_FILE" 2>/dev/null | awk '{print $1}')

  while kill -0 $PROXY_PID 2>/dev/null; do
    sleep 5
    NEW_CHECKSUM=$(md5sum "$SECRETS_FILE" 2>/dev/null | awk '{print $1}')
    if [ "$CHECKSUM" != "$NEW_CHECKSUM" ]; then
      echo "[mtproxy] Secrets file changed, reloading..."
      download_configs
      kill $PROXY_PID 2>/dev/null
      wait $PROXY_PID 2>/dev/null || true
      break
    fi
  done

  if ! kill -0 $PROXY_PID 2>/dev/null; then
    echo "[mtproxy] Process exited, restarting in 2s..."
    sleep 2
  fi
done
