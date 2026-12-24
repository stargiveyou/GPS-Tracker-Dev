#!/bin/bash
# 최신 백업을 임시 DB에 복원해 보고, 운영 DB와 행 수·버전을 비교한 뒤 임시 DB를 지운다.
# launchd가 매달 실행한다 (com.gps.restore-test.plist). 손으로 돌려도 된다.
set -eu
set -o pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/backup.env" ]; then set -a; . "$HERE/backup.env"; set +a; fi

: "${BACKUP_DIR:?BACKUP_DIR를 설정하세요}"
DB_NAME="${DB_NAME:-gps}"
PG_BIN="${PG_BIN:-}"
[ -n "$PG_BIN" ] && PATH="$PG_BIN:$PATH"
log_dir="$BACKUP_DIR/logs"
mkdir -p "$log_dir"
log() { echo "$(date '+%Y-%m-%d %H:%M:%S') [복원 시험] $*" | tee -a "$log_dir/backup.log"; }

latest="$(ls -1t "$BACKUP_DIR"/db/gps-*.dump 2>/dev/null | head -1 || true)"
[ -n "$latest" ] || { log "실패: 백업 파일이 없습니다"; exit 1; }

tmp_db="gps_restore_test_$(date +%s)"
cleanup() { dropdb --if-exists "$tmp_db" >/dev/null 2>&1 || true; }
trap cleanup EXIT

createdb "$tmp_db"
pg_restore --no-owner --exit-on-error --dbname="$tmp_db" "$latest"

count_sql="select (select count(*) from groups) || ' ' || (select count(*) from spots) || ' ' ||
                  (select count(*) from spot_images) || ' ' || (select count(*) from spot_changes) || ' ' ||
                  (select version from content_version where id = 1)"
restored="$(psql -X -At -d "$tmp_db" -c "$count_sql")"
live="$(psql -X -At -d "$DB_NAME" -c "$count_sql")"

log "파일: $(basename "$latest")"
log "복원본 (코스 지점 사진 이력 버전): $restored"
log "운영DB (코스 지점 사진 이력 버전): $live"

# 사진 파일이 백업 폴더에 모두 있는지 확인
missing=0
if [ -d "$BACKUP_DIR/media" ]; then
  while IFS= read -r p; do
    [ -z "$p" ] && continue
    [ -f "$BACKUP_DIR/media/$p" ] || { missing=$((missing + 1)); log "사진 없음: $p"; }
  done < <(psql -X -At -d "$tmp_db" -c "select path from spot_images union select cover_path from groups where cover_path is not null")
fi

if [ "$missing" -gt 0 ]; then
  log "실패: 백업에 없는 사진 $missing개"
  exit 1
fi
log "통과 (백업 시점 이후의 변경만큼 운영DB 숫자가 더 클 수 있다)"
