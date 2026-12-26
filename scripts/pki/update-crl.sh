#!/usr/bin/env bash
# Regenera a CRL (válida por 365 dias) e opcionalmente revoga um certificado antes.
# Uso:
#   scripts/pki/update-crl.sh                 # apenas renova a CRL
#   scripts/pki/update-crl.sh <cert.crt>      # revoga <cert.crt> e regenera a CRL
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

need openssl
need sha256sum
assert_outside_repo

[[ -f "${PKI_PRIV}/ca.key" ]] || die "Não encontrei ${PKI_PRIV}/ca.key (restaure do backup offline antes)."
[[ -f "${PKI_CNF}" ]]         || die "Não encontrei ${PKI_CNF}."

read_secret PKI_CA_PASS "Senha da CA raiz (ca.key)" 0

if [[ $# -eq 1 ]]; then
  [[ -f "$1" ]] || die "Certificado não encontrado: $1"
  info "Revogando $1…"
  openssl ca -config "${PKI_CNF}" -passin env:PKI_CA_PASS -revoke "$1"
fi

info "Gerando nova CRL (365 dias)…"
openssl ca -gencrl -config "${PKI_CNF}" -crlexts crl_ext -passin env:PKI_CA_PASS \
  -out "${PKI_PUB}/crl.pem" 2>/dev/null
chmod 644 "${PKI_PUB}/crl.pem"

install -m 644 "${PKI_PUB}/crl.pem" "${SITE_PKI}/crl.pem"
fp_set crl_sha256 "$(fp_crl "${PKI_PUB}/crl.pem")"

info "CRL atualizada em ${SITE_PKI}/crl.pem"
openssl crl -in "${SITE_PKI}/crl.pem" -noout -issuer -lastupdate -nextupdate
