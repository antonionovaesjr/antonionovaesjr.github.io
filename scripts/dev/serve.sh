#!/usr/bin/env bash
# Servidor local para testar o site (Web Crypto funciona em http://localhost).
set -euo pipefail
PORT="${PORT:-8080}"
cd "$(dirname "${BASH_SOURCE[0]}")/../../public"
echo "➜ http://localhost:${PORT}/pki/verificar.html"
exec python3 -m http.server "${PORT}" --bind 127.0.0.1
