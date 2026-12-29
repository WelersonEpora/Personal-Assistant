#!/usr/bin/env bash
# Backup diário dos arquivos da PRODUÇÃO (áudios, fotos de aluno e imagens de
# exercício): um .tar.gz com os três volumes Docker. O banco não entra aqui - o
# backup.sh do servidor02-infra já faz o pg_dump de todos os databases.
#
# - Local: $BACKUP_DESTINO, 7 diários e 4 semanais (domingo, UTC). Cada arquivo é
#   conferido antes de entrar na rotação.
# - Externo (com BACKUP_RCLONE_DESTINO): os arquivos soltos, com rclone copy. Só
#   sobe o que falta, em vez de um .tar.gz inteiro por dia. A regra do bucket
#   apaga objetos com mais de 35 dias; o que ainda existe na produção sobe de novo
#   no dia seguinte, e o que foi excluído some de lá.
#
# Cron do usuário deploy na servidor02 (depois do backup do banco):
#   45 10 * * * BACKUP_RCLONE_DESTINO=oci:backups-servidor02/personal-assistant-files bash /opt/apps/personal-assistant/app/scripts/backup-arquivos.sh >> /opt/backups/personal-assistant-files/backup.log 2>&1
#
# Restaurar um volume (backend parado; repetir para os outros dois):
#   docker run --rm -v personal-assistant_audio_data:/data/audio_data -v /opt/backups/personal-assistant-files/diario:/b:ro alpine:3.20 \
#     tar -xzf /b/arquivos-AAAA-MM-DD.tar.gz -C /data ./audio_data
set -euo pipefail
umask 077

PROJETO="${PROJETO:-personal-assistant}"
DESTINO="${BACKUP_DESTINO:-/opt/backups/personal-assistant-files}"
ALPINE="${ALPINE:-alpine:3.20}"
VOLUMES=(audio_data foto_data exercicio_imagem_data)
DIARIOS=7
SEMANAIS=4
HOJE="$(date -u +%F)"

log() { echo "$(date -u +'%F %T') $*"; }
falhar() { log "ERRO: $*"; exit 1; }

mkdir -p "$DESTINO/diario" "$DESTINO/semanal"
arquivo="$DESTINO/diario/arquivos-$HOJE.tar.gz"
parcial="$arquivo.parcial"
soltos=""
trap 'rm -rf "$parcial" ${soltos:+"$soltos"}' EXIT

montagens=()
for v in "${VOLUMES[@]}"; do
  # Sem esta checagem, o "docker run -v" criaria um volume vazio em silêncio.
  docker volume inspect "${PROJETO}_$v" >/dev/null 2>&1 || falhar "volume ${PROJETO}_$v não existe."
  montagens+=(-v "${PROJETO}_$v:/data/$v:ro")
done

docker run --rm "${montagens[@]}" "$ALPINE" tar -czf - -C /data . >"$parcial" || falhar "tar dos volumes falhou."
total="$(tar -tzf "$parcial" | grep -vc '/$')" || falhar "o arquivo gerado está vazio ou corrompido."
mv "$parcial" "$arquivo"
log "OK: $(basename "$arquivo") ($(du -h "$arquivo" | cut -f1), $total arquivos)"

if [ "$(date -u +%u)" = 7 ]; then cp "$arquivo" "$DESTINO/semanal/"; fi

# O nome tem a data: a ordem alfabética é a cronológica. "find" não falha com a
# pasta vazia (o "ls" falharia e, com pipefail, pararia o script aqui).
rotacionar() { find "$DESTINO/$1" -name "arquivos-*.tar.gz" | sort -r | tail -n +$(($2 + 1)) | xargs -r rm -f; }
rotacionar diario "$DIARIOS"
rotacionar semanal "$SEMANAIS"

if [ -n "${BACKUP_RCLONE_DESTINO:-}" ]; then
  soltos="$(mktemp -d "$DESTINO/.soltos.XXXXXX")"
  tar -xzf "$arquivo" -C "$soltos"
  rclone copy "$soltos" "$BACKUP_RCLONE_DESTINO" || falhar "a cópia para $BACKUP_RCLONE_DESTINO falhou."
  log "OK: copiado para $BACKUP_RCLONE_DESTINO"
fi
