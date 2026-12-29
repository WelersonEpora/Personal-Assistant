#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

cd "$ROOT_DIR"

COMPOSE_FILE="docker/compose.prod.yml"
# Vem do .env de cada ambiente (docs/adr/0032): personal-assistant na produção,
# personal-assistant-hml no HML. Sem a chave, para: o padrão errado publicaria
# um ambiente por cima do outro.
COMPOSE_PROJECT="$(grep -E '^COMPOSE_PROJECT=' .env | tail -1 | cut -d= -f2- | tr -d '"\r' || true)"
if [ -z "$COMPOSE_PROJECT" ]; then
  echo "ERRO: defina COMPOSE_PROJECT no .env." >&2
  exit 1
fi
DC=(docker compose -p "$COMPOSE_PROJECT" --project-directory . -f "$COMPOSE_FILE")

echo "========================================"
echo " Personal Assistant - Deploy ($COMPOSE_PROJECT)"
echo "========================================"

echo "[1/6] Baixando imagens..."
"${DC[@]}" pull

echo "[2/6] Atualizando containers..."
"${DC[@]}" up -d --remove-orphans

echo "[3/6] Aguardando backend iniciar..."
sleep 10

echo "[4/6] Executando migrations..."
"${DC[@]}" exec -T backend npm run db:migrate

echo "[5/6] Executando seeders pendentes..."
"${DC[@]}" exec -T backend npm run db:seed

echo "[6/6] Limpando imagens antigas..."
docker image prune -f

echo "========================================"
echo " Deploy concluído com sucesso!"
echo "========================================"
