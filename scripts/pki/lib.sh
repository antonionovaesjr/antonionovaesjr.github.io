#!/usr/bin/env bash
# Funções/variáveis compartilhadas pelos scripts da PKI. Use via `source`.
set -euo pipefail
umask 077

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
SITE_ROOT="${SITE_ROOT:-${REPO_ROOT}/public}"
SITE_PKI="${SITE_ROOT}/pki"

PKI_HOME="${PKI_HOME:-${HOME}/.minha-pki}"
PKI_PRIV="${PKI_HOME}/private"
PKI_PUB="${PKI_HOME}/public"
PKI_DB="${PKI_HOME}/db"
PKI_CNF="${PKI_HOME}/openssl-ca.cnf"

PKI_EMAIL="${PKI_EMAIL:-contato@antonionovaesjr.com.br}"
PKI_BASE_URL="${PKI_BASE_URL:-https://antonionovaesjr.com.br/pki}"

die()  { printf '❌ %s\n' "$*" >&2; exit 1; }
info() { printf '➜ %s\n' "$*" >&2; }
need() { command -v "$1" >/dev/null 2>&1 || die "Comando '$1' não encontrado. ${2:-}"; }

# Garante que nenhum material privado fique dentro do repositório Git.
assert_outside_repo() {
  local real_home real_repo
  mkdir -p "${PKI_HOME}"
  real_home="$(cd "${PKI_HOME}" && pwd -P)"
  real_repo="$(cd "${REPO_ROOT}" && pwd -P)"
  case "${real_home}/" in
    "${real_repo}/"*) die "PKI_HOME (${real_home}) está dentro do repositório. Use um caminho fora dele." ;;
  esac
}

# Lê senha do ambiente, do terminal (sem eco) ou via diálogo gráfico (zenity).
# $1=nome da var, $2=prompt, $3=confirmar(1/0)
read_secret() {
  local var="$1" prompt="$2" confirm="${3:-0}" a b
  if [[ -n "${!var:-}" ]]; then export "${var?}"; return; fi
  if [[ -t 0 ]]; then
    read -r -s -p "${prompt}: " a; echo >&2
    [[ ${#a} -ge 8 ]] || die "Senha precisa de pelo menos 8 caracteres."
    if [[ "${confirm}" == 1 ]]; then
      read -r -s -p "Confirme: " b; echo >&2
      [[ "${a}" == "${b}" ]] || die "Senhas não conferem."
    fi
  elif command -v zenity >/dev/null 2>&1 && [[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]]; then
    a="$(zenity --password --title="${prompt}")" || die "Operação cancelada."
    [[ -n "${a}" ]] || die "Senha vazia."
  else
    die "Defina ${var} ou rode interativamente."
  fi
  printf -v "${var}" '%s' "${a}"
  export "${var?}"
}

# SHA-256 do DER de um certificado/chave/CRL, formatado AA:BB:...
fp_cert()   { openssl x509 -in "$1" -outform DER | sha256sum | awk '{print toupper($1)}' | sed 's/../&:/g;s/:$//'; }
fp_pubkey() { openssl pkey -pubin -in "$1" -outform DER | sha256sum | awk '{print toupper($1)}' | sed 's/../&:/g;s/:$//'; }
fp_crl()    { openssl crl -in "$1" -outform DER | sha256sum | awk '{print toupper($1)}' | sed 's/../&:/g;s/:$//'; }

# Atualiza uma chave em public/pki/fingerprints.json preservando as demais.
FP_KEYS=(ca_sha256 sign_sha256 pubkey_sha256 crl_sha256 pgp_fingerprint)
fp_set() {
  local key="$1" val="$2" file="${SITE_PKI}/fingerprints.json" k v out=""
  mkdir -p "${SITE_PKI}"
  declare -A cur=()
  if [[ -f "${file}" ]]; then
    for k in "${FP_KEYS[@]}"; do
      cur[$k]="$(sed -n "s/.*\"${k}\": *\"\([^\"]*\)\".*/\1/p" "${file}" | head -n1)"
    done
  fi
  cur[$key]="${val}"
  for k in "${FP_KEYS[@]}"; do
    v="${cur[$k]:-}"
    out+="${out:+,\n}  \"${k}\": \"${v}\""
  done
  printf '{\n%b,\n  "updated": "%s"\n}\n' "${out}" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "${file}"
  chmod 644 "${file}"
}
