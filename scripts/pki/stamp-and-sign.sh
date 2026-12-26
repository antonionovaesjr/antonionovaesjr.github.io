#!/usr/bin/env bash
# Pipeline completo em 1 comando (PDF, DOCX, ODT, XLSX, ODS, PPTX, ODP):
#   1) Converte para PDF via LibreOffice headless (se não for PDF)
#   2) Estampa rodapé visual discreto (Cert SHA-256, Orig SHA-256, UTC, verify.antonionovaesjr.com.br)
#   3) Aplica assinatura PAdES embutida no PDF via pyHanko (selo válido no Adobe/LibreOffice/Okular)
#   4) Gera assinatura destacada <saida>.sig sobre o PDF final (para verify.antonionovaesjr.com.br)
#
# Uso:
#   scripts/pki/stamp-and-sign.sh [opções] <arquivo.pdf|.docx|.odt|...>
#
# Opções:
#   --all-pages        Estampa em todas as páginas (padrão)
#   --last-page        Estampa apenas na última página
#   --out <arq.pdf>    Caminho do PDF de saída (padrão: <base>-assinado.pdf)
#   --tsa <url>        URL de carimbo de tempo RFC 3161 (ex.: http://timestamp.digicert.com)
#   --reason <texto>   Motivo registrado na assinatura PAdES
#   --location <texto> Local registrado na assinatura PAdES
#   --no-pades         Pula a assinatura PAdES embutida (faz apenas carimbo + .sig)
#   --no-sig           Pula a geração do arquivo .sig (faz apenas carimbo + PAdES embutido)
#   --gui              Exibe confirmação/erro via diálogo gráfico (zenity) — ideal para macro
#   --stamp-only       Apenas estampa o rodapé (sem PAdES e sem .sig)
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

need gs "Instale ghostscript (sudo apt install ghostscript)."
need openssl
need sha256sum

VERIFY_URL="${VERIFY_URL:-https://verify.antonionovaesjr.com.br}"
MODE="all"
OUT_PDF=""
DO_PADES=1
DO_SIG=1
GUI_MODE=0
TSA_URL=""
REASON="Assinado digitalmente — Verificar em ${VERIFY_URL}"
LOCATION=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --last-page)            MODE="last"; shift ;;
    --all-pages)            MODE="all"; shift ;;
    --out)                  [[ $# -ge 2 ]] || die "--out requer um caminho"; OUT_PDF="$2"; shift 2 ;;
    --tsa)                  [[ $# -ge 2 ]] || die "--tsa requer uma URL"; TSA_URL="$2"; shift 2 ;;
    --reason)               [[ $# -ge 2 ]] || die "--reason requer um texto"; REASON="$2"; shift 2 ;;
    --location)             [[ $# -ge 2 ]] || die "--location requer um texto"; LOCATION="$2"; shift 2 ;;
    --no-pades)             DO_PADES=0; shift ;;
    --no-sig)               DO_SIG=0; shift ;;
    --gui)                  GUI_MODE=1; shift ;;
    --stamp-only|--no-sign) DO_PADES=0; DO_SIG=0; shift ;;
    -h|--help)              sed -n '2,20p' "$0"; exit 0 ;;
    --)                     shift; break ;;
    -*)                     die "Opção desconhecida: $1" ;;
    *)                      break ;;
  esac
done

[[ $# -eq 1 ]] || die "Uso: $0 [opções] <arquivo>"
INPUT="$1"
[[ -f "${INPUT}" ]] || die "Arquivo não encontrado: ${INPUT}"

# Localiza pyhanko no PATH ou em ~/.local/bin (pipx)
PYHANKO_BIN=""
if [[ "${DO_PADES}" == 1 ]]; then
  if command -v pyhanko >/dev/null 2>&1; then
    PYHANKO_BIN="$(command -v pyhanko)"
  elif [[ -x "${HOME}/.local/bin/pyhanko" ]]; then
    PYHANKO_BIN="${HOME}/.local/bin/pyhanko"
  else
    die "pyhanko não encontrado. Instale com: pipx install pyhanko-cli (ou use --no-pades)."
  fi
fi

TMPDIR_WORK="$(mktemp -d)"
chmod 700 "${TMPDIR_WORK}"
trap 'rm -rf "${TMPDIR_WORK}"' EXIT

EXT="${INPUT##*.}"
EXT_LC="${EXT,,}"
BASE="${INPUT%.*}"

# 1) Se não for PDF, converte via LibreOffice headless
if [[ "${EXT_LC}" == "pdf" ]]; then
  SRC_PDF="${INPUT}"
else
  need libreoffice "Para converter .${EXT_LC} para PDF, instale o LibreOffice."
  info "Convertendo ${INPUT} para PDF via LibreOffice…"
  libreoffice "-env:UserInstallation=file://${TMPDIR_WORK}/lo-profile" \
    --headless --convert-to pdf --outdir "${TMPDIR_WORK}" "${INPUT}" >/dev/null 2>&1 \
    || die "Falha ao converter ${INPUT} para PDF."
  SRC_PDF="${TMPDIR_WORK}/$(basename "${BASE}").pdf"
  [[ -f "${SRC_PDF}" ]] || die "PDF convertido não encontrado em ${SRC_PDF}."
fi

[[ -n "${OUT_PDF}" ]] || OUT_PDF="${BASE}-assinado.pdf"
if [[ "$(readlink -f "${SRC_PDF}")" == "$(readlink -f "${OUT_PDF}" 2>/dev/null || echo "")" ]]; then
  die "O arquivo de saída não pode sobrescrever o arquivo de entrada."
fi

# 2) Metadados de auditoria (pré-carimbo)
ORIG_SHA256="$(sha256sum "${SRC_PDF}" | awk '{print $1}')"
ORIG_SHORT="${ORIG_SHA256:0:16}...${ORIG_SHA256: -8}"
STAMP_UTC="$(date -u '+%Y-%m-%d %H:%M UTC')"

CERT_FILE=""
if [[ -f "${PKI_PUB}/sign.crt" ]]; then
  CERT_FILE="${PKI_PUB}/sign.crt"
elif [[ -f "${SITE_PKI}/sign.crt" ]]; then
  CERT_FILE="${SITE_PKI}/sign.crt"
fi

if [[ -n "${CERT_FILE}" ]]; then
  CERT_FP="$(openssl x509 -in "${CERT_FILE}" -outform DER | sha256sum | awk '{print toupper($1)}')"
  CERT_SHORT="${CERT_FP:0:12}...${CERT_FP: -8}"
else
  CERT_SHORT="ver site"
fi

TOTAL_PAGES="$(gs -q -dNODISPLAY -dNOSAFER -c "(${SRC_PDF}) (r) file runpdfbegin pdfpagecount = quit" 2>/dev/null || echo 1)"

ps_esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/(/\\(/g; s/)/\\)/g'; }
LINE1="$(ps_esc "Assinado digitalmente por Antonio Novaes Jr  |  Cert SHA-256: ${CERT_SHORT}  |  ${STAMP_UTC}")"
LINE2="$(ps_esc "Orig SHA-256: ${ORIG_SHORT}  |  Verificar autenticidade: ${VERIFY_URL}")"

PS_STAMP="${TMPDIR_WORK}/stamp.ps"
if [[ "${MODE}" == "last" ]]; then
  COND_PS="1 add ${TOTAL_PAGES} eq"
else
  COND_PS="pop true"
fi

cat > "${PS_STAMP}" <<EOF
<<
  /EndPage {
    2 eq { pop false } {
      ${COND_PS} {
        gsave
          currentpagedevice /PageSize get aload pop pop /pw exch def
          /m 36 def
          0.78 setgray
          0.4 setlinewidth
          m 25 moveto pw m sub 25 lineto stroke
          0.38 setgray
          /Helvetica findfont 6.8 scalefont setfont
          m 16 moveto (${LINE1}) show
          m 8 moveto (${LINE2}) show
        grestore
      } if
      true
    } ifelse
  } bind
>> setpagedevice
EOF

# 3) Detecta se o PDF já tem assinatura anterior (co-assinatura incremental preserva a assinatura existente)
ALREADY_SIGNED=0
if grep -a -q '/ByteRange' "${SRC_PDF}"; then
  ALREADY_SIGNED=1
fi

STAMPED_PDF="${TMPDIR_WORK}/stamped.pdf"
if [[ "${ALREADY_SIGNED}" == 1 ]]; then
  info "PDF já possui assinatura anterior — pulando Ghostscript para preservar a assinatura existente (co-assinatura incremental)."
  cp "${SRC_PDF}" "${STAMPED_PDF}"
else
  info "Estampando rodapé (${MODE}, ${TOTAL_PAGES} pág.)…"
  gs -q -dBATCH -dNOPAUSE -dSAFER \
     -sDEVICE=pdfwrite \
     -dCompatibilityLevel=1.7 \
     -dAutoRotatePages=/None \
     -sOutputFile="${STAMPED_PDF}" \
     "${PS_STAMP}" -f "${SRC_PDF}"
fi

# Lê a senha da sign.key UMA única vez (reusada no PAdES e no .sig)
if [[ "${DO_PADES}" == 1 || "${DO_SIG}" == 1 ]]; then
  [[ -f "${PKI_PRIV}/sign.key" ]] || die "Chave não encontrada: ${PKI_PRIV}/sign.key"
  read_secret PKI_SIGN_PASS "Senha da chave de assinatura (sign.key)" 0
fi

# 4) Assinatura PAdES embutida via pyHanko
umask 022
if [[ "${DO_PADES}" == 1 ]]; then
  [[ -f "${PKI_PUB}/sign.crt" ]] || die "Certificado não encontrado: ${PKI_PUB}/sign.crt"
  [[ -f "${PKI_PUB}/ca.crt" ]]   || die "CA não encontrada: ${PKI_PUB}/ca.crt"

  PASSFILE="${TMPDIR_WORK}/pass.txt"
  (umask 077; printf '%s' "${PKI_SIGN_PASS}" > "${PASSFILE}")

  SIG_FIELD="Sig_Antonio_$(date -u +%Y%m%d%H%M%S)"
  pades_args=()
  if [[ "${ALREADY_SIGNED}" == 1 ]]; then
    # Modo co-assinatura: desenha o rodapé discreto como selo visual PAdES incremental
    # (preserva 100% intacta a assinatura anterior do documento!)
    PYHANKO_CFG="${TMPDIR_WORK}/pyhanko.yml"
    cat > "${PYHANKO_CFG}" <<EOF
stamp-styles:
  footer:
    type: text
    border-width: 0.4
    text-box-style:
      font-size: 7
      leading: 9
    inner-content-layout:
      x-align: left
      y-align: mid
      margins:
        left: 6
        right: 6
        top: 2
        bottom: 2
    stamp-text: "Assinado digitalmente por %(signer)s  |  ${STAMP_UTC}\nCert SHA-256: ${CERT_SHORT}  |  Verificar: ${VERIFY_URL}"
EOF
    pades_args+=(--config "${PYHANKO_CFG}")
    SIG_SPEC="-1/36,8,560,32/${SIG_FIELD}"
  else
    SIG_SPEC="${SIG_FIELD}"
  fi

  pades_args+=(
    sign addsig
    --field "${SIG_SPEC}"
    --use-pades
    --name "Antonio Novaes Jr"
    --contact-info "${PKI_EMAIL}"
    --reason "${REASON}"
  )
  [[ "${ALREADY_SIGNED}" == 1 ]] && pades_args+=(--style-name footer)
  [[ -n "${LOCATION}" ]] && pades_args+=(--location "${LOCATION}")
  [[ -n "${TSA_URL}" ]]  && pades_args+=(--timestamp-url "${TSA_URL}")

  info "Aplicando assinatura PAdES embutida (pyHanko)…"
  PYTHONWARNINGS=ignore "${PYHANKO_BIN}" "${pades_args[@]}" \
    pemder \
    --key "${PKI_PRIV}/sign.key" \
    --cert "${PKI_PUB}/sign.crt" \
    --chain "${PKI_PUB}/ca.crt" \
    --passfile "${PASSFILE}" \
    "${STAMPED_PDF}" "${OUT_PDF}"
else
  cp "${STAMPED_PDF}" "${OUT_PDF}"
  chmod 644 "${OUT_PDF}"
fi

FINAL_SHA256="$(sha256sum "${OUT_PDF}" | awk '{print $1}')"

# 5) Assinatura destacada .sig SOBRE o PDF final (carimbado + PAdES)
if [[ "${DO_SIG}" == 1 ]]; then
  info "Gerando assinatura destacada (.sig) sobre o PDF final…"
  "${SCRIPT_DIR}/sign-file.sh" "${OUT_PDF}" >/dev/null
fi

if [[ "${GUI_MODE}" == 1 ]] && command -v zenity >/dev/null 2>&1; then
  GUI_NOTE="assinatura PAdES embutida + rodapé"
  [[ "${ALREADY_SIGNED}" == 1 ]] && GUI_NOTE="co-assinatura PAdES incremental — assinatura anterior preservada"
  zenity --info --width=480 --title="PDF Assinado com Sucesso" \
    --text="Arquivo pronto (${GUI_NOTE}):\n\n${OUT_PDF}\n\nValidação em 1 passo:\n${VERIFY_URL}" || true
fi

cat <<EOF

✅ Concluído:
   PDF final:        ${OUT_PDF}
   PAdES embutido:   $([[ "${DO_PADES}" == 1 ]] && echo "sim (Adobe / LibreOffice / Okular)" || echo "não")
   Assinatura .sig:  $([[ "${DO_SIG}" == 1 ]] && echo "${OUT_PDF}.sig" || echo "não")
   Orig SHA-256:     ${ORIG_SHA256}
   Final SHA-256:    ${FINAL_SHA256}
   Verificação:      ${VERIFY_URL}
EOF
