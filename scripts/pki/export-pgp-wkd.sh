#!/usr/bin/env bash
# Exporta a chave PGP pública para o site e publica via WKD (Web Key Directory, método direto).
# Uso: export-pgp-wkd.sh [email]   (padrão: contato@antonionovaesjr.com.br)
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

need gpg "Instale gnupg."
EMAIL="${1:-${PKI_EMAIL}}"
[[ "${EMAIL}" == *@* ]] || die "E-mail inválido: ${EMAIL}"

gpg --list-keys "<${EMAIL}>" >/dev/null 2>&1 \
  || die "Nenhuma chave para ${EMAIL} no seu chaveiro. Crie com:
   gpg --quick-gen-key '${EMAIL}' ed25519 sign 3y
   gpg --quick-add-key <FINGERPRINT> cv25519 encr 3y"

FPR="$(gpg --with-colons --fingerprint "<${EMAIL}>" | awk -F: '/^fpr:/{print $10; exit}')"
DOMAIN="${EMAIL#*@}"
# gpg --with-wkd-hash imprime, abaixo da uid, a linha "<hash-zbase32>@<domínio>"
WKD_HASH="$(gpg --with-wkd-hash --list-keys "<${EMAIL}>" \
  | grep -oE "[a-z0-9]{32}@${DOMAIN//./\\.}" | head -n1 | cut -d@ -f1 || true)"
[[ ${#WKD_HASH} -eq 32 ]] || die "Não consegui calcular o hash WKD."

WKD_DIR="${SITE_ROOT}/.well-known/openpgpkey"
umask 022
mkdir -p "${SITE_PKI}" "${WKD_DIR}/hu"

info "Exportando pgp.asc (armored, mínima)…"
gpg --export-options export-minimal --armor --export "${FPR}" > "${SITE_PKI}/pgp.asc"

info "Gerando WKD: ${WKD_DIR}/hu/${WKD_HASH}"
# Remove binários antigos e publica só a uid do e-mail
find "${WKD_DIR}/hu" -type f -delete
gpg --export-options export-minimal --export-filter "keep-uid=mbox=${EMAIL}" \
  --export "${FPR}" > "${WKD_DIR}/hu/${WKD_HASH}"
: > "${WKD_DIR}/policy"

fp_set pgp_fingerprint "${FPR}"

cat <<EOF

✅ PGP publicado
   Fingerprint: ${FPR}
   Arquivos:    public/pki/pgp.asc
                public/.well-known/openpgpkey/hu/${WKD_HASH}
                public/.well-known/openpgpkey/policy

Envie aos keyservers:
   gpg --export ${FPR} | curl -T - https://keys.openpgp.org
   #   (ou: gpg --keyserver hkps://keys.openpgp.org --send-keys ${FPR}  e confirme o e-mail recebido)
   gpg --keyserver hkps://keyserver.ubuntu.com --send-keys ${FPR}

GitHub (https://github.com/antonionovaesjr.gpg):
   gpg --armor --export ${FPR}   # cole em Settings → SSH and GPG keys → New GPG key

Teste após o deploy:
   gpg --auto-key-locate clear,wkd --locate-external-keys ${EMAIL}
   https://metacode.biz/openpgp/web-key-directory  (checker externo)
EOF
