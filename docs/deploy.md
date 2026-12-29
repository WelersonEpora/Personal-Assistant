# Publicação do MVP

Este documento cobre o que falta configurar para publicar o Personal
Assistant num servidor — os artefatos (Dockerfiles, `docker/compose.prod.yml`,
`nginx.conf`, `.github/workflows/ci-cd.yml`) já existem no repositório; o
que falta é específico do ambiente real (servidor, domínio, credenciais),
que este MVP deliberadamente não inventa.

## Build de produção

```bash
docker build -t personal-assistant-backend ./backend
docker build -t personal-assistant-frontend ./frontend
```

O backend não tem passo de build (JavaScript puro) — a imagem só instala
dependências de produção (`npm ci --omit=dev`). O frontend builda com Vite
(`npm run build`) num estágio intermediário e serve os estáticos resultantes
com nginx (build multi-stage, ver `frontend/Dockerfile`).

## Ambientes e CI/CD (`.github/workflows/ci-cd.yml`)

HML e produção ficam na servidor02 (docs/adr/0032 tem a tabela de pastas, bancos,
portas e endereços). **A branch decide o destino:** `hml` → HML, `main` →
produção. Todo push/PR roda os testes; push nas duas branches também publica as
imagens arm64 no GHCR (`:hml` + `hml-sha-…`, `:latest` + `sha-…`) e roda
`scripts/deploy.sh` por SSH.

Secrets do repositório: `SERVIDOR02_HOST`, `SERVIDOR02_USER` (ubuntu) e
`SERVIDOR02_SSH_KEY`. A produção só faz deploy com a variável
`DEPLOY_PRODUCAO_SERVIDOR02=true` (ligada desde a virada, 2026-12-29).

### Preparar um ambiente na servidor02

1. Banco: `cd /opt/apps/infra/postgres && ./scripts/criar-app.sh personal_assistant_hml`
   (produção: `personal_assistant`). O script mostra a senha uma única vez e chama
   o banco de `POSTGRES_DATABASE`; aqui a chave é `POSTGRES_DB`.
2. Clonar o repositório na pasta do ambiente (HML: `git clone -b hml`).
3. `.env` a partir do `.env.example`: `COMPOSE_PROJECT`, `*_IMAGE_TAG`,
   `FRONTEND_PORT`, `POSTGRES_*`, `JWT_SECRET` e `GEMINI_API_KEY`. No HML, também
   `RADAR_JOB_ATIVO=false` e `ACOMPANHAMENTO_MENSAL_JOB_ATIVO=false`.
4. Endereço e certificado no Nginx Proxy Manager, apontando para `FRONTEND_PORT`.

### Copiar os dados da produção

O `.tar` tem dados pessoais e de saúde: apagar depois de usar.

```bash
# exportar (só lê). Na servidor01, com PG_CONTAINER=personal-assistant-postgres-1
bash scripts/exportar-dados.sh > dados.tar

# importar na servidor02: o destino é o do .env do clone em que o script está.
# HML: substitui tudo, pedindo confirmação. Produção: só com destino vazio.
bash /opt/apps/personal-assistant-hml/app/scripts/importar-dados.sh dados.tar
bash /opt/apps/personal-assistant-hml/app/scripts/deploy.sh
```

Na virada: parar frontend e backend da servidor01 **antes** de exportar, importar
na produção nova **antes** do primeiro deploy dela, ligar
`DEPLOY_PRODUCAO_SERVIDOR02` e só então fazer o merge na `main`.

## Subir em produção

```bash
cp .env.example .env   # ajustar todos os valores para o ambiente real
bash scripts/deploy.sh   # pull + up -d + migrations + seeders pendentes + limpeza de imagens antigas
```

- O backend nunca expõe porta no host (`expose`, não `ports`) — só o
  `frontend` fica acessível externamente; o nginx do frontend faz proxy
  interno de `/api` e `/health` para o `backend` pela rede Docker (mesma
  origem, sem CORS).
- Rollback: trocar `BACKEND_IMAGE_TAG`/`FRONTEND_IMAGE_TAG` no `.env` para
  uma tag anterior e rodar `scripts/deploy.sh` de novo — sem editar o
  compose.

### Primeiro usuário

Não existe cadastro público neste MVP (seção 12 do pedido original —
superfície de auth mínima). Depois do primeiro deploy, criar o primeiro
personal trainer real dentro do container do backend:

```bash
docker compose -p personal-assistant --project-directory . -f docker/compose.prod.yml \
  exec backend npm run criar-usuario -- --nome="Fulano" --email="fulano@exemplo.com" --senha="uma-senha-forte"
```

`scripts/deploy.sh` roda `npm run db:seed` (`db:seed:all`) genericamente a
cada deploy, mesmo critério de `db:migrate`: cada seeder só executa uma vez
(controle próprio do `sequelize-cli`, tabela `sequelize_data`), então um
novo seeder adicionado ao repositório (ex.: catálogo global de exercícios,
`docs/adr/0013-catalogo-exercicios-ficha-treino.md`) é aplicado sozinho no
próximo deploy, sem precisar editar `scripts/deploy.sh` (mesmo padrão do
AgroMind). O seeder de desenvolvimento
(`database/seeders/20260825110000-seed-usuario-dev.js`, credenciais fracas
fixas `personal@dev.local` / `personal123`) é o único caso especial: ele
mesmo verifica `NODE_ENV === "production"` e não faz nada nesse caso, então
nunca cria esse usuário em produção mesmo rodando dentro do `db:seed`
genérico.

## Domínio e TLS

HTTPS pelo Nginx Proxy Manager da VM, um host por ambiente, apontando para a
`FRONTEND_PORT` (publicada só em 127.0.0.1).

## Health checks

- Backend: `GET /health` (fora do prefixo `/api/v1`, não é recurso de
  domínio) — retorna `{ status: "ok", service, timestamp }`. Configurado
  como `HEALTHCHECK` da imagem Docker (`backend/Dockerfile`).
- Frontend: `HEALTHCHECK` da imagem Docker faz `wget --spider` em `/`
  (nginx respondendo com os estáticos da SPA).
- Postgres: é o compartilhado da servidor02 (`servidor02-infra`), fora deste
  compose.

## Logs

O backend usa `pino` (JSON estruturado em produção, `NODE_ENV=production`);
`docker logs <container>` (ou `docker compose logs -f backend`) já são
suficientes para o volume deste MVP — sem stack de agregação de logs
(ELK, Loki etc.) por ora.

## Backup

Tudo pelo cron do usuário `deploy` na servidor02, com cópia no bucket privado
`backups-servidor02` (objetos apagados após 35 dias).

- **Bancos** (10:00 UTC): `backup.sh` do repositório `servidor02-infra`, um dump por
  database (produção e HML) em `/opt/backups/postgres`. A restauração está no README
  de lá.
- **Arquivos da produção** (10:45 UTC): `scripts/backup-arquivos.sh`, um `.tar.gz` com
  `audio_data`, `foto_data` e `exercicio_imagem_data` em
  `/opt/backups/personal-assistant-files` (7 diários, 4 semanais). O bucket recebe os
  arquivos soltos. Restauração no cabeçalho do script; log em `backup.log`. Os
  arquivos do HML não têm backup: vêm da produção.

## Variáveis de ambiente

Ver `.env.example` (raiz) — usado tanto pelo Docker Compose quanto pelo
backend (`env_file` em `compose.prod.yml`). Nunca commitar o `.env` real;
gerar `JWT_SECRET` novo por ambiente (`openssl rand -hex 32`).
