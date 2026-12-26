# PKI pessoal, PGP/WKD e verificação

Guia operacional da mini-PKI X.509 (assinatura de LibreOffice, Microsoft Word, ONLYOFFICE, PDFs e arquivos) e da chave OpenPGP (WKD + `keys.openpgp.org`) publicadas em `https://antonionovaesjr.com.br/pki/`.

## Modelo de confiança

```
Antonio Novaes Root CA  (RSA 4096, 10 anos, offline)
        └── Antonio Novaes Jr <contato@…>  (RSA 4096, 3 anos)
              keyUsage: digitalSignature, nonRepudiation
              EKU: emailProtection, codeSigning,
                   1.3.6.1.5.5.7.3.36 (RFC 9336 Document Signing),
                   1.3.6.1.4.1.311.10.3.12 (Microsoft Document Signing)
```

| Onde | O quê | Versionado? |
|---|---|---|
| `~/.minha-pki/private/` (700) | `ca.key`, `sign.key`, `assinatura.p12`, `sign.csr` (600) | **Nunca** |
| `~/.minha-pki/db/`, `openssl-ca.cnf` | banco da CA (serial, index, CRL number) | Não (faça backup junto com a CA) |
| `public/pki/` | `ca.crt`, `sign.crt`, `pubkey.pem`, `crl.pem`, `pgp.asc`, `fingerprints.json` | Sim |
| `public/.well-known/openpgpkey/` | `hu/<hash>`, `policy` | Sim |

Os scripts recusam `PKI_HOME` dentro do repositório, o `.gitignore` bloqueia `*.key *.p12 *.pfx *.csr *.srl private/`, e o `s3-sync.sh` aborta se encontrar esses arquivos em `public/`.

## 1. Criar a PKI

```bash
scripts/pki/setup-pki.sh            # pede 3 senhas: CA, chave de assinatura, .p12
# variáveis opcionais: PKI_HOME, PKI_EMAIL, PKI_BASE_URL, FORCE=1
```

Verifique:

```bash
openssl x509 -in public/pki/sign.crt -noout -text | less
openssl verify -CAfile public/pki/ca.crt public/pki/sign.crt
```

## 2. LibreOffice (Linux)

```bash
sudo apt install libnss3-tools      # Fedora: nss-tools | openSUSE: mozilla-nss-tools
scripts/pki/install-nss.sh
```

1. *Ferramentas → Opções → LibreOffice → Segurança → Certificado…* → escolha o perfil `~/.pki/nssdb` (ou o do Firefox, se preferir importar lá) → reinicie.
2. Documento ODF: *Arquivo → Assinaturas digitais → Assinar documento*.
3. PDF: *Arquivo → Exportar como PDF → Assinaturas digitais* → selecione o certificado (opcional: TSA, ex. `http://timestamp.digicert.com`).
4. PDF existente: abra no LibreOffice Draw → *Arquivo → Assinar PDF existente*.

## 3. Microsoft Word (Windows)

1. Copie `~/.minha-pki/private/assinatura.p12` (pode renomear para `.pfx` se preferir) e `public/pki/ca.crt` para o Windows por canal seguro.
2. **Instalar a CA raiz (para validar):** clique duas vezes em `ca.crt` → *Instalar Certificado* → *Usuário Atual* (ou *Máquina Local*) → *Colocar todos os certificados no repositório a seguir* → **Autoridades de Certificação Raiz Confiáveis**.
3. **Instalar a chave de assinatura:** clique duas vezes em `assinatura.p12` → *Usuário Atual* → informe a senha do `.p12` → marque *Tornar esta chave exportável* apenas se necessário → repositório **Pessoal**.
   - Se usar Windows antigo que recuse o `.p12` gerado pelo OpenSSL 3, reexporte com `-legacy`:
     ```bash
     openssl pkcs12 -export -legacy -name "Antonio Novaes Jr" \
       -inkey ~/.minha-pki/private/sign.key -in ~/.minha-pki/public/sign.crt \
       -certfile ~/.minha-pki/public/ca.crt -out ~/.minha-pki/private/assinatura-legacy.p12
     ```
4. **Assinar no Word:** *Arquivo → Informações → Proteger Documento → Adicionar uma Assinatura Digital* (ou *Inserir → Linha de Assinatura*) → selecione `Antonio Novaes Jr`.

## 4. ONLYOFFICE Desktop Editors

- **Linux:** usa o mesmo NSS (`~/.pki/nssdb`) — após `install-nss.sh`, *Proteção → Assinatura → Adicionar assinatura digital* lista o certificado. Se não aparecer, selecione o arquivo `~/.minha-pki/private/assinatura.p12` diretamente na caixa de seleção de certificado.
- **Windows:** usa o repositório do Windows instalado no passo 3 (`assinatura.p12` em *Pessoal* e `ca.crt` em *Autoridades de Certificação Raiz Confiáveis*).
- Assinaturas digitais do ONLYOFFICE se aplicam a DOCX/XLSX/PPTX; para PDF use LibreOffice.

## 5. Carimbo visual no rodapé + Assinatura nos apps (LibreOffice, ONLYOFFICE e E-mail)

> **Regra criptográfica:** o carimbo visual precisa ser inserido **antes** da assinatura criptográfica final para que o rodapé faça parte dos bytes assinados (sem quebrar o hash nem a assinatura). Um PDF não pode conter o próprio SHA-256 final dentro de si mesmo; por isso o carimbo exibe o **Cert SHA-256** (fingerprint do certificado), o **Orig SHA-256** (hash do arquivo pré-carimbo), a data UTC e `https://verify.antonionovaesjr.com.br`.

### A. Automático em 1 comando: Carimbo + PAdES (pyHanko) + `.sig`
O script `stamp-and-sign.sh` executa o fluxo inteiro de forma automática (pede a senha da `sign.key` **uma única vez**):
1. Converte `.docx`/`.odt`/`.xlsx`/`.ods`/`.pptx`/`.odp` para PDF via LibreOffice headless (se não for PDF).
2. Estampa o rodapé discreto **antes** da assinatura.
3. Aplica a **assinatura PAdES embutida** no PDF via `pyHanko` (selo válido no Adobe Reader, LibreOffice e Okular).
4. Gera o arquivo `.sig` sobre o PDF final (validável em `https://verify.antonionovaesjr.com.br`).

```bash
# Dependência única (ambiente isolado via pipx):
pipx install pyhanko-cli

# Uso diário:
scripts/pki/stamp-and-sign.sh relatorio.pdf
scripts/pki/stamp-and-sign.sh --last-page contrato.docx
scripts/pki/stamp-and-sign.sh --tsa http://timestamp.digicert.com parecer.pdf

# Validar a assinatura PAdES via CLI:
pyhanko sign validate --trust public/pki/ca.crt relatorio-assinado.pdf
```

*(Opções úteis: `--no-pades`, `--no-sig`, `--stamp-only` se preferir assinar manualmente no LibreOffice Draw.)*

### B. LibreOffice Writer (`.odt`/PDF) e ONLYOFFICE (`.docx`)
Adicione este rodapé discreto (fonte 7pt cinza) ao seu modelo padrão (`.ott` / `.dotx`) **antes** de assinar no app:

```text
Assinado digitalmente por Antonio Novaes Jr  |  Cert X.509 SHA-256: 344E35366FC1...26B977E4
Verificar autenticidade e baixar CA raiz: https://verify.antonionovaesjr.com.br
```

Depois assine normalmente pelo aplicativo (*LibreOffice → Arquivo → Assinaturas digitais* ou *Exportar como PDF → Assinaturas digitais*; *ONLYOFFICE → Proteção → Assinatura → Adicionar assinatura digital*).

### C. E-mail (Thunderbird / Evolution / Outlook — OpenPGP e S/MIME)
Configure o rodapé abaixo como assinatura automática da conta `contato@antonionovaesjr.com.br` — o cliente de e-mail insere o rodapé **antes** de calcular a assinatura criptográfica da mensagem:

```text
--
Antonio Novaes Jr
contato@antonionovaesjr.com.br | https://antonionovaesjr.com.br
OpenPGP: C3BE B41C DAE1 32D2 CAAD  D173 93DA A95F 7306 D982
X.509:   344E35366FC1...26B977E4
Verificar assinatura: https://verify.antonionovaesjr.com.br
```

No **Thunderbird**: *Configurações da conta → Criptografia de ponta a ponta* → selecione sua chave OpenPGP (ou importe `~/.minha-pki/private/assinatura.p12` em S/MIME) e marque **Assinar digitalmente mensagens por padrão**.

### D. Assinar qualquer arquivo avulso sem carimbo (`.sig`)

```bash
scripts/pki/sign-file.sh relatorio.pdf      # gera relatorio.pdf.sig + imprime SHA-256
```

Quem recebe valida em `https://verify.antonionovaesjr.com.br/` (100% client-side; também acessível em `https://antonionovaesjr.com.br/pki/verificar.html`) ou:

```bash
openssl dgst -sha256 -verify pubkey.pem -signature relatorio.pdf.sig relatorio.pdf
```

## 6. PGP + WKD + keys.openpgp.org

```bash
gpg --quick-gen-key 'Antonio Novaes Jr <contato@antonionovaesjr.com.br>' ed25519 sign 3y
gpg --quick-add-key <FPR> cv25519 encr 3y
scripts/pki/export-pgp-wkd.sh contato@antonionovaesjr.com.br
```

O script gera `public/pki/pgp.asc`, `public/.well-known/openpgpkey/hu/<hash>` (binário), `policy`, atualiza o fingerprint em `fingerprints.json` e imprime os comandos para envio aos keyservers.

### Publicar no `https://keys.openpgp.org/`
1. Envie a chave (ou faça upload de `public/pki/pgp.asc` em `https://keys.openpgp.org/upload`):
   ```bash
   gpg --keyserver hkps://keys.openpgp.org --send-keys <FPR>
   ```
2. **Importante:** acesse o e-mail de confirmação enviado pelo `keys.openpgp.org` para `contato@antonionovaesjr.com.br` e clique no link de verificação — sem essa confirmação, o diretório publica a chave sem o endereço de e-mail (UID) pesquisável.

Teste após o deploy:

```bash
gpg --auto-key-locate clear,wkd --locate-external-keys contato@antonionovaesjr.com.br
curl -sI https://antonionovaesjr.com.br/.well-known/openpgpkey/policy
```

> WKD exige HTTPS válido, `policy` existente e **sem redirecionamento** em `/.well-known/`. No CloudFront, confirme que não há regra/Function reescrevendo esse caminho (ex.: adicionando `index.html`).

## 7. Deploy (S3 + CloudFront) com MIME corretos

```bash
S3_BUCKET=<bucket> CF_DISTRIBUTION_ID=<id> scripts/deploy/s3-sync.sh --dryrun
S3_BUCKET=<bucket> CF_DISTRIBUTION_ID=<id> scripts/deploy/s3-sync.sh
```

| Caminho | Content-Type |
|---|---|
| `pki/ca.crt`, `pki/sign.crt` | `application/x-x509-ca-cert` |
| `pki/pubkey.pem`, `pki/crl.pem` | `application/x-pem-file` |
| `pki/pgp.asc` | `text/plain; charset=utf-8` |
| `.well-known/openpgpkey/hu/*` | `application/octet-stream` |
| `.well-known/openpgpkey/policy` | `text/plain; charset=utf-8` |

Para WKD funcionar a partir de clientes web, adicione no CloudFront (Response headers policy) `Access-Control-Allow-Origin: *` para `/.well-known/openpgpkey/*`.

## 8. Backup offline da `ca.key` (obrigatório)

A CA só é necessária para emitir/renovar/revogar. Mantenha-a **fora** da máquina do dia a dia:

```bash
tar -C ~/.minha-pki -czf - private/ca.key db openssl-ca.cnf public/ca.crt \
  | gpg --symmetric --cipher-algo AES256 -o ca-backup-$(date +%F).tar.gz.gpg
# Copie para 2 mídias (ex.: pendrive cifrado + cópia em papel/QR com paperkey) guardadas em locais diferentes.
shred -u ~/.minha-pki/private/ca.key     # depois de confirmar a restauração do backup
```

Restauração: `gpg -d ca-backup-*.tar.gz.gpg | tar -C ~/.minha-pki -xzf -`.

## 9. Ciclo de vida

- **Renovar `sign.crt`** (antes de 3 anos): restaure a CA, gere nova chave/CSR e emita com `openssl ca -config ~/.minha-pki/openssl-ca.cnf -extensions v3_sign -days 1095 …`, recopie os públicos e rode `install-nss.sh`.
- **Revogar:** `openssl ca -config ~/.minha-pki/openssl-ca.cnf -revoke <cert>` e `openssl ca -gencrl -config … -crlexts crl_ext -out public/pki/crl.pem`, depois deploy.
- **CRL** vale 365 dias: regenere anualmente mesmo sem revogações.
