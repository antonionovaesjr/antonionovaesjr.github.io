#!/usr/bin/env bash
# Assina um arquivo: gera <arquivo>.sig (RSA PKCS#1 v1.5 + SHA-256, binário)
# compatível com /pki/verificar.html e `openssl dgst -verify`.
# Senha: interativa ou via PKI_SIGN_PASS.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[[ $# -eq 1 ]] || die "Uso: $0 <arquivo>"
FILE="$1"
[[ -f "${FILE}" ]] || die "Arquivo não encontrado: ${FILE}"
KEY="${PKI_PRIV}/sign.key"
[[ -f "${KEY}" ]] || die "Chave não encontrada: ${KEY} (rode setup-pki.sh ou ajuste PKI_HOME)."
need openssl

pass_args=()
[[ -n "${PKI_SIGN_PASS:-}" ]] && pass_args=(-passin env:PKI_SIGN_PASS)

umask 022
openssl dgst -sha256 -sign "${KEY}" "${pass_args[@]}" -out "${FILE}.sig" "${FILE}"

# Autoverificação com a chave pública publicada
if [[ -f "${PKI_PUB}/pubkey.pem" ]]; then
  openssl dgst -sha256 -verify "${PKI_PUB}/pubkey.pem" -signature "${FILE}.sig" "${FILE}" >/dev/null \
    || die "Autoverificação falhou!"
fi

echo "Assinatura: ${FILE}.sig"
echo "SHA-256:    $(sha256sum "${FILE}" | awk '{print $1}')"
