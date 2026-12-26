# antonionovaesjr.com.br

Site pessoal/profissional estático (HTML/CSS/JS puro, sem build) servido via AWS S3 + CloudFront.

```
public/              # raiz publicada no S3
  index.html  projetos.html  conteudo.html  contato.html  404.html
  assets/            # CSS/JS
  data/              # projetos.json, artigos.json (cards)
  pki/               # verificar.html + artefatos PÚBLICOS da PKI
  .well-known/       # WKD (gerado por scripts/pki/export-pgp-wkd.sh)
scripts/pki/         # setup-pki, install-nss, sign-file, export-pgp-wkd
scripts/deploy/      # s3-sync.sh
scripts/dev/         # serve.sh
docs/PKI.md          # guia completo da PKI / PGP / deploy
```

- Rodar localmente: `scripts/dev/serve.sh` → http://localhost:8080
- Deploy: `S3_BUCKET=… CF_DISTRIBUTION_ID=… scripts/deploy/s3-sync.sh`
- Conteúdo: edite `public/data/*.json`.

> O scaffold CronApp legado (`pom.xml`, `src/`, `config/`) não faz parte do site publicado.
