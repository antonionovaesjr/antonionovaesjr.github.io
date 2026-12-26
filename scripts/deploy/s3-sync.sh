#!/usr/bin/env bash
# Publica public/ no S3 com Content-Type corretos e invalida o CloudFront.
# Uso: S3_BUCKET=meu-bucket CF_DISTRIBUTION_ID=E123 scripts/deploy/s3-sync.sh [--dryrun]
set -euo pipefail
command -v aws >/dev/null || { echo "aws cli não encontrado" >&2; exit 1; }
: "${S3_BUCKET:?Defina S3_BUCKET}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/public"
DRY=("$@")

# Defesa extra: nunca publicar material privado
if find "${ROOT}" -type f \( -name '*.key' -o -name '*.p12' -o -name '*.pfx' -o -name '*.csr' -o -name '*.srl' \) | grep -q .; then
  echo "❌ Material privado encontrado em public/. Abortando." >&2; exit 1
fi

DEST="s3://${S3_BUCKET}"
CC_HTML="public, max-age=300"
CC_PKI="public, max-age=3600"

# 1) Tudo, exceto arquivos com MIME especial
#    Sem --delete para preservar outros apps/caminhos no bucket (ex.: relatorio-servicos/, .well-known/atproto-did)
aws s3 sync "${ROOT}" "${DEST}" "${DRY[@]}" \
  --exclude 'pki/*.crt' --exclude 'pki/*.pem' --exclude 'pki/pgp.asc' --exclude '.well-known/*' \
  --cache-control "${CC_HTML}"

# 2) Artefatos com Content-Type explícito
put() { # $1=padrão include  $2=content-type
  aws s3 cp "${ROOT}" "${DEST}" --recursive "${DRY[@]}" \
    --exclude '*' --include "$1" --content-type "$2" --cache-control "${CC_PKI}"
}
put 'pki/ca.crt'                    'application/x-x509-ca-cert'
put 'pki/sign.crt'                  'application/x-x509-ca-cert'
put 'pki/pubkey.pem'                'application/x-pem-file'
put 'pki/crl.pem'                   'application/x-pem-file'
put 'pki/pgp.asc'                   'text/plain; charset=utf-8'
put '.well-known/openpgpkey/hu/*'   'application/octet-stream'
put '.well-known/openpgpkey/policy' 'text/plain; charset=utf-8'

if [[ -n "${CF_DISTRIBUTION_ID:-}" && ${#DRY[@]} -eq 0 ]]; then
  aws cloudfront create-invalidation --distribution-id "${CF_DISTRIBUTION_ID}" --paths '/*' >/dev/null
  echo "✅ Invalidação do CloudFront criada."
fi
