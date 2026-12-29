#!/usr/bin/env bash
# Exporta os dados da PRODUÇÃO (banco + arquivos) num único .tar, na saída padrão.
# Só lê: pg_dump em transação somente leitura e volumes montados com :ro.
# Par do scripts/importar-dados.sh (docs/adr/0032).
#
# Uso, no servidor onde a produção está, como deploy:
#   PG_CONTAINER=personal-assistant-postgres-1 bash exportar-dados.sh > dados.tar   # servidor01
#   bash exportar-dados.sh > dados.tar                                              # servidor02
#
# O arquivo tem dados pessoais e de saúde: apague depois de importar.
set -euo pipefail

PG_CONTAINER="${PG_CONTAINER:-postgres}"
BANCO="${BANCO:-personal_assistant}"
USUARIO="${USUARIO:-personal_assistant}"
PROJETO="${PROJETO:-personal-assistant}"
ALPINE="${ALPINE:-alpine:3.20}"
VOLUMES=(audio_data foto_data exercicio_imagem_data)

log() { echo "$(date -u +'%F %T') $*" >&2; }

if [ -t 1 ]; then
  log "ERRO: redirecione a saída para um arquivo ou pipe."
  exit 1
fi

umask 077
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

for v in "${VOLUMES[@]}"; do
  # Sem esta checagem, o "docker run -v" criaria um volume vazio e exportaria nada.
  docker volume inspect "${PROJETO}_$v" >/dev/null || { log "ERRO: volume ${PROJETO}_$v não existe."; exit 1; }
done

pg() { docker exec -i -e PGOPTIONS="-c default_transaction_read_only=on" "$PG_CONTAINER" "$@"; }

log "Banco $BANCO..."
pg pg_dump -U "$USUARIO" -d "$BANCO" -Fc --no-owner --no-privileges </dev/null >"$TMP/banco.dump"
pg psql -X -q -At -v ON_ERROR_STOP=1 -U "$USUARIO" -d "$BANCO" >"$TMP/contagens.txt" <<'SQL'
SELECT tablename || ' ' || (xpath('/row/c/text()', query_to_xml(format('SELECT count(*) AS c FROM %I.%I', schemaname, tablename), false, true, '')))[1]::text
FROM pg_tables WHERE schemaname = 'public' ORDER BY tablename COLLATE "C";
SQL

for v in "${VOLUMES[@]}"; do
  log "Arquivos ${PROJETO}_$v..."
  docker run --rm -v "${PROJETO}_$v":/data:ro "$ALPINE" tar -cf - -C /data . </dev/null >"$TMP/$v.tar"
done

tar -cf - -C "$TMP" .
log "OK."
