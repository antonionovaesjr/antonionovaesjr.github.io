#!/usr/bin/env bash
# Importa ca.crt (confiável) e assinatura.p12 no NSS do usuário (~/.pki/nssdb),
# usado por LibreOffice, ONLYOFFICE Desktop, Firefox/Chromium e Okular no Linux.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

if ! command -v certutil >/dev/null 2>&1 || ! command -v pk12util >/dev/null 2>&1; then
  die "certutil/pk12util ausentes. Instale:
   Debian/Ubuntu: sudo apt install libnss3-tools
   Fedora/RHEL:   sudo dnf install nss-tools
   openSUSE:      sudo zypper install mozilla-nss-tools
   Arch:          sudo pacman -S nss"
fi

NSSDB="${NSSDB:-${HOME}/.pki/nssdb}"
CA_CRT="${PKI_PUB}/ca.crt"
P12="${PKI_PRIV}/assinatura.p12"
[[ -f "${CA_CRT}" ]] || die "Não encontrei ${CA_CRT}. Rode setup-pki.sh antes."
[[ -f "${P12}" ]]    || die "Não encontrei ${P12}. Rode setup-pki.sh antes."

if [[ ! -f "${NSSDB}/cert9.db" ]]; then
  info "Criando banco NSS em ${NSSDB}"
  mkdir -p "${NSSDB}"; chmod 700 "${NSSDB}"
  certutil -N -d "sql:${NSSDB}" --empty-password
fi

CA_NICK="Antonio Novaes Root CA"
certutil -D -d "sql:${NSSDB}" -n "${CA_NICK}" 2>/dev/null || true
info "Importando CA raiz como confiável…"
certutil -A -d "sql:${NSSDB}" -n "${CA_NICK}" -t "CT,C,C" -i "${CA_CRT}"

info "Importando assinatura.p12…"
if [[ -n "${PKI_P12_PASS:-}" ]]; then
  pk12util -i "${P12}" -d "sql:${NSSDB}" -W "${PKI_P12_PASS}"
else
  pk12util -i "${P12}" -d "sql:${NSSDB}"
fi

info "Certificados no NSS:"
certutil -L -d "sql:${NSSDB}"
cat >&2 <<'EOF'

✅ Pronto. No LibreOffice: Ferramentas → Opções → LibreOffice → Segurança → Certificado…
   selecione o perfil NSS (~/.pki/nssdb) e reinicie. Depois: Arquivo → Assinaturas digitais.
EOF
