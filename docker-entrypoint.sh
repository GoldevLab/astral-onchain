#!/bin/sh
set -eu

katana --dev --dev.no-fee --http.addr 127.0.0.1 --http.port 5050 &

echo "esperando a Katana"
ready=0
i=0
while [ "$i" -lt 60 ]; do
  if curl -sf -X POST http://127.0.0.1:5050 \
    -H 'content-type: application/json' \
    -d '{"jsonrpc":"2.0","id":1,"method":"starknet_chainId","params":[]}' >/dev/null; then
    ready=1
    break
  fi
  i=$((i + 1))
  sleep 1
done
if [ "$ready" -ne 1 ]; then
  echo "Katana no arrancó" >&2
  exit 1
fi

cd /opt/astral
sozo migrate
exec astral-web
