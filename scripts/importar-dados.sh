#!/usr/bin/env bash
# Importa no ambiente DESTE clone o .tar gerado por scripts/exportar-dados.sh
# (docs/adr/0032). Roda na servidor02, como deploy:
#
#   bash /opt/apps/personal-assistant-hml/app/scripts/importar-dados.sh dados.tar
#
# O destino é o do .env da raiz do clone:
#   - HML (tudo com "hml" no nome): APAGA banco e arquivos do HML e põe os novos.
#   - Produção: só aceita destino VAZIO (sem tabelas e sem arquivos). É para a
#     virada; nunca sobrescreve uma produção em uso.
#
# O banco entra numa transação só: se falhar, fica como estava. No fim, compara a
# contagem de linhas por tabela com a da origem.
set -euo pipefail

ARQUIVO="${1:-}"
PG_CONTAINER="${PG_CONTAINER:-postgres}"
ALPINE="${ALPINE:-alpine:3.20}"
APP_DIR="${APP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
VOLUMES=(audio_data foto_data exercicio_imagem_data)

log() { echo "$(date -u +'%F %T') $*"; }
falhar() { log "ERRO: $*" >&2; exit 1; }

[ -f "$ARQUIVO" ] || falhar "uso: $0 <dados.tar>"
[ -f "$APP_DIR/.env" ] || falhar "$APP_DIR/.env não existe."

# Lê uma chave do .env sem executar o arquivo.
valor() { { grep -E "^$1=" "$APP_DIR/.env" || true; } | tail -1 | cut -d= -f2- | tr -d "\"'\r"; }

PROJETO="$(valor COMPOSE_PROJECT)"
BANCO="$(valor POSTGRES_DB)"
USUARIO="$(valor POSTGRES_USER)"
for n in PROJETO BANCO USUARIO; do
  [ -n "${!n}" ] || falhar "$n vazio (confira COMPOSE_PROJECT, POSTGRES_DB e POSTGRES_USER no .env)."
done

# Os três com "hml", ou nenhum: uma mistura é .env errado.
HML=0
case "$PROJETO" in *hml*) HML=$((HML + 1)) ;; esac
case "$BANCO" in *hml*) HML=$((HML + 1)) ;; esac
case "$USUARIO" in *hml*) HML=$((HML + 1)) ;; esac
[ "$HML" = 0 ] || [ "$HML" = 3 ] || falhar "projeto, banco e usuário misturam HML e produção: $PROJETO, $BANCO, $USUARIO."

pg() { docker exec -i "$PG_CONTAINER" "$@"; }
sql() { pg psql -X -q -At -v ON_ERROR_STOP=1 -U "$USUARIO" -d "$BANCO" -c "$1" </dev/null; }
arquivos_no_volume() { docker run --rm -v "${PROJETO}_$1":/data:ro "$ALPINE" sh -c 'find /data -type f | wc -l' </dev/null; }

[ "$(sql 'SELECT rolsuper FROM pg_roles WHERE rolname = current_user')" = "f" ] || falhar "$USUARIO é superusuário."

for v in "${VOLUMES[@]}"; do
  docker volume inspect "${PROJETO}_$v" >/dev/null 2>&1 ||
    docker volume create --label "com.docker.compose.project=$PROJETO" --label "com.docker.compose.volume=$v" "${PROJETO}_$v" >/dev/null
done

if [ "$HML" = 0 ]; then
  [ "$(sql "SELECT count(*) FROM pg_tables WHERE schemaname = 'public'")" = 0 ] ||
    falhar "o banco de produção $BANCO já tem tabelas. Nada foi alterado."
  for v in "${VOLUMES[@]}"; do
    [ "$(arquivos_no_volume "$v")" = 0 ] || falhar "o volume de produção ${PROJETO}_$v já tem arquivos. Nada foi alterado."
  done
fi

umask 077
TMP="$(mktemp -d)"
PARADO=""
ao_sair() {
  rm -rf "$TMP"
  if [ -n "$PARADO" ]; then docker start "$PARADO" >/dev/null || true; fi
}
trap ao_sair EXIT

tar -xf "$ARQUIVO" -C "$TMP"
for f in banco.dump contagens.txt audio_data.tar foto_data.tar exercicio_imagem_data.tar; do
  [ -s "$TMP/$f" ] || falhar "arquivo incompleto: falta $f."
done
pg pg_restore --list <"$TMP/banco.dump" >/dev/null || falhar "o dump do banco não pôde ser lido."

if [ "$HML" = 3 ] && [ "${CONFIRMAR:-}" != "HML" ]; then
  echo "O HML ($BANCO e arquivos de $PROJETO) será APAGADO e substituído."
  read -r -p "Digite HML para continuar: " resposta
  [ "$resposta" = "HML" ] || falhar "cancelado."
fi

PARADO="$(docker ps -q --filter "label=com.docker.compose.project=$PROJETO" --filter "label=com.docker.compose.service=backend")"
if [ -n "$PARADO" ]; then
  log "Parando o backend de $PROJETO..."
  docker stop "$PARADO" >/dev/null
fi

log "Carregando o banco $BANCO..."
# Convertido antes, num arquivo: num pipe direto, uma falha do pg_restore no meio
# chegaria ao psql como fim normal e a transação seria gravada pela metade.
pg pg_restore -f - --no-owner --no-privileges --no-comments <"$TMP/banco.dump" >"$TMP/banco.sql" ||
  falhar "a conversão do dump falhou; o banco não foi alterado."
{
  echo "DROP SCHEMA IF EXISTS public CASCADE;"
  echo "CREATE SCHEMA public;"
  cat "$TMP/banco.sql"
} | pg psql -X -q -v ON_ERROR_STOP=1 --single-transaction -U "$USUARIO" -d "$BANCO" >/dev/null ||
  falhar "a carga falhou; o banco ficou como estava."

for v in "${VOLUMES[@]}"; do
  log "Copiando ${PROJETO}_$v..."
  docker run --rm -i -v "${PROJETO}_$v":/data "$ALPINE" \
    sh -c 'find /data -mindepth 1 -delete && tar -xf - -C /data' <"$TMP/$v.tar" ||
    falhar "a cópia de $v falhou (o banco já foi carregado). Rode de novo no HML; na produção, esvazie o destino antes."
  origem="$(tar -tf "$TMP/$v.tar" | grep -vc '/$' || true)"
  destino="$(arquivos_no_volume "$v")"
  [ "$origem" = "$destino" ] || falhar "$v: $origem arquivos na origem e $destino no destino."
done

pg psql -X -q -At -v ON_ERROR_STOP=1 -U "$USUARIO" -d "$BANCO" >"$TMP/destino.txt" <<'SQL'
SELECT tablename || ' ' || (xpath('/row/c/text()', query_to_xml(format('SELECT count(*) AS c FROM %I.%I', schemaname, tablename), false, true, '')))[1]::text
FROM pg_tables WHERE schemaname = 'public' ORDER BY tablename COLLATE "C";
SQL
if diff "$TMP/contagens.txt" "$TMP/destino.txt"; then
  log "OK: $(wc -l <"$TMP/destino.txt") tabelas com a mesma contagem da origem."
elif [ "$HML" = 3 ]; then
  log "AVISO: contagens diferentes (acima). Normal só se a produção recebeu dados durante a exportação."
else
  falhar "contagens diferentes (acima). Não vire a produção sem entender o motivo."
fi

log "Concluído. Agora rode o deploy deste ambiente (aplica as migrations pendentes)."
