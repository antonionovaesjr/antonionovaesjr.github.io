#!/usr/bin/env bash
# Cria a mini-PKI pessoal: CA raiz (10 anos) + certificado de assinatura (3 anos).
# Chaves privadas ficam em $PKI_HOME/private (padrão: ~/.minha-pki/private).
# Senhas: interativas, ou via PKI_CA_PASS / PKI_SIGN_PASS / PKI_P12_PASS.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

need openssl
need sha256sum
assert_outside_repo

[[ ! -e "${PKI_PRIV}/ca.key" || "${FORCE:-0}" == 1 ]] \
  || die "Já existe ${PKI_PRIV}/ca.key. Use FORCE=1 para recriar (isso INVALIDA tudo que foi assinado)."

mkdir -p "${PKI_PRIV}" "${PKI_PUB}" "${PKI_DB}/newcerts"
chmod 700 "${PKI_HOME}" "${PKI_PRIV}" "${PKI_DB}"
chmod 755 "${PKI_PUB}"
: > "${PKI_DB}/index.txt"
openssl rand -hex 16 > "${PKI_DB}/serial"
echo 1000 > "${PKI_DB}/crlnumber"

cat > "${PKI_CNF}" <<EOF
[ ca ]
default_ca = CA_default

[ CA_default ]
dir              = ${PKI_HOME}
database         = \$dir/db/index.txt
new_certs_dir    = \$dir/db/newcerts
serial           = \$dir/db/serial
crlnumber        = \$dir/db/crlnumber
certificate      = \$dir/public/ca.crt
private_key      = \$dir/private/ca.key
default_md       = sha256
default_crl_days = 365
policy           = policy_any
unique_subject   = no
email_in_dn      = yes
copy_extensions  = none

[ policy_any ]
countryName            = optional
organizationName       = optional
commonName             = supplied
emailAddress           = optional

[ req ]
distinguished_name = req_dn
string_mask        = utf8only
[ req_dn ]

[ v3_ca ]
basicConstraints       = critical, CA:TRUE
keyUsage               = critical, keyCertSign, cRLSign
subjectKeyIdentifier   = hash
authorityKeyIdentifier = keyid:always

[ v3_sign ]
basicConstraints       = CA:FALSE
keyUsage               = critical, digitalSignature, nonRepudiation
extendedKeyUsage       = emailProtection, codeSigning, 1.3.6.1.5.5.7.3.36, 1.3.6.1.4.1.311.10.3.12
subjectKeyIdentifier   = hash
authorityKeyIdentifier = keyid, issuer
subjectAltName         = email:${PKI_EMAIL}
authorityInfoAccess    = caIssuers;URI:${PKI_BASE_URL}/ca.crt
crlDistributionPoints  = URI:${PKI_BASE_URL}/crl.pem

[ crl_ext ]
authorityKeyIdentifier = keyid:always
EOF
chmod 600 "${PKI_CNF}"

read_secret PKI_CA_PASS   "Senha da CA raiz (ca.key)" 1
read_secret PKI_SIGN_PASS "Senha da chave de assinatura (sign.key)" 1
read_secret PKI_P12_PASS  "Senha de exportação do assinatura.p12" 1

info "Gerando CA raiz RSA 4096 (10 anos)…"
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 -aes-256-cbc \
  -pass env:PKI_CA_PASS -out "${PKI_PRIV}/ca.key"
openssl req -x509 -new -config "${PKI_CNF}" -extensions v3_ca -sha256 -days 3650 \
  -key "${PKI_PRIV}/ca.key" -passin env:PKI_CA_PASS \
  -subj "/C=BR/O=Antonio Novaes Jr/CN=Antonio Novaes Root CA" \
  -out "${PKI_PUB}/ca.crt"

info "Gerando chave e certificado de assinatura (3 anos)…"
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 -aes-256-cbc \
  -pass env:PKI_SIGN_PASS -out "${PKI_PRIV}/sign.key"
openssl req -new -config "${PKI_CNF}" -sha256 \
  -key "${PKI_PRIV}/sign.key" -passin env:PKI_SIGN_PASS \
  -subj "/C=BR/O=Antonio Novaes Jr/CN=Antonio Novaes Jr/emailAddress=${PKI_EMAIL}" \
  -out "${PKI_PRIV}/sign.csr"
openssl ca -batch -notext -config "${PKI_CNF}" -extensions v3_sign -days 1095 \
  -passin env:PKI_CA_PASS -in "${PKI_PRIV}/sign.csr" -out "${PKI_PUB}/sign.crt" 2>/dev/null

openssl x509 -in "${PKI_PUB}/sign.crt" -pubkey -noout > "${PKI_PUB}/pubkey.pem"

info "Gerando CRL inicial…"
openssl ca -gencrl -config "${PKI_CNF}" -crlexts crl_ext -passin env:PKI_CA_PASS \
  -out "${PKI_PUB}/crl.pem" 2>/dev/null

info "Exportando assinatura.p12 (LibreOffice/ONLYOFFICE/NSS)…"
openssl pkcs12 -export -name "Antonio Novaes Jr" \
  -inkey "${PKI_PRIV}/sign.key" -passin env:PKI_SIGN_PASS \
  -in "${PKI_PUB}/sign.crt" -certfile "${PKI_PUB}/ca.crt" \
  -passout env:PKI_P12_PASS -out "${PKI_PRIV}/assinatura.p12"

chmod 600 "${PKI_PRIV}"/*
chmod 644 "${PKI_PUB}"/*

openssl verify -CAfile "${PKI_PUB}/ca.crt" "${PKI_PUB}/sign.crt" >/dev/null \
  || die "Cadeia de certificados inválida."

info "Publicando APENAS artefatos públicos em ${SITE_PKI}/"
mkdir -p "${SITE_PKI}"
for f in ca.crt sign.crt pubkey.pem crl.pem; do
  install -m 644 "${PKI_PUB}/${f}" "${SITE_PKI}/${f}"
done
fp_set ca_sha256     "$(fp_cert "${PKI_PUB}/ca.crt")"
fp_set sign_sha256   "$(fp_cert "${PKI_PUB}/sign.crt")"
fp_set pubkey_sha256 "$(fp_pubkey "${PKI_PUB}/pubkey.pem")"
fp_set crl_sha256    "$(fp_crl "${PKI_PUB}/crl.pem")"

cat >&2 <<EOF

✅ PKI criada.
   Privado (NUNCA versionar): ${PKI_PRIV}/{ca.key,sign.key,assinatura.p12}
   Público (site):            ${SITE_PKI}/{ca.crt,sign.crt,pubkey.pem,crl.pem,fingerprints.json}

   CA   SHA-256: $(fp_cert "${PKI_PUB}/ca.crt")
   Sign SHA-256: $(fp_cert "${PKI_PUB}/sign.crt")

Próximos passos:
   1. Backup OFFLINE de ${PKI_PRIV}/ca.key (veja docs/PKI.md) e remova-a desta máquina.
   2. scripts/pki/install-nss.sh   # LibreOffice/ONLYOFFICE/Firefox no Linux
   3. scripts/pki/sign-file.sh <arquivo>
EOF
