#!/bin/bash
# DB와 사진을 맥미니 밖 디스크로 백업한다. launchd가 매일 실행한다 (com.gps.backup.plist).
# 설정은 같은 폴더의 backup.env (커밋 금지, backup.env.example 참고)
# DB 접속은 libpq 환경 변수(PGHOST, PGPORT, PGUSER, PGPASSWORD 또는 ~/.pgpass)를 쓴다.
set -eu
set -o pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/backup.env" ]; then set -a; . "$HERE/backup.env"; set +a; fi

: "${BACKUP_DIR:?BACKUP_DIR(맥미니 밖 디스크의 백업 폴더)를 설정하세요}"
: "${MEDIA_DIR:?MEDIA_DIR(사진 폴더)를 설정하세요}"
DB_NAME="${DB_NAME:-gps}"
KEEP_DAYS="${KEEP_DAYS:-30}"
PG_BIN="${PG_BIN:-}"
[ -n "$PG_BIN" ] && PATH="$PG_BIN:$PATH"

stamp="$(date +%Y%m%d-%H%M%S)"
log_dir="$BACKUP_DIR/logs"
log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" | tee -a "$log_dir/backup.log"; }
notify_fail() {
  log "실패: $1"
  if command -v osascript >/dev/null 2>&1; then
    osascript -e "display notification \"$1\" with title \"GPS 백업 실패\"" >/dev/null 2>&1 || true
  fi
  exit 1
}

# 외부 디스크가 빠져 있으면 맥미니 안에 몰래 쌓이지 않도록 멈춘다
[ -d "$BACKUP_DIR" ] || { echo "백업 폴더가 없습니다: $BACKUP_DIR (외부 디스크 연결 확인)" >&2; exit 1; }
mkdir -p "$BACKUP_DIR/db" "$BACKUP_DIR/media" "$log_dir"
[ -w "$BACKUP_DIR/db" ] || notify_fail "백업 폴더에 쓸 수 없습니다"

dump="$BACKUP_DIR/db/gps-$stamp.dump"
pg_dump --format=custom --no-owner --dbname="$DB_NAME" --file="$dump.part" || notify_fail "pg_dump 실패"
pg_restore --list "$dump.part" >/dev/null || notify_fail "덤프 파일을 읽을 수 없습니다"
mv "$dump.part" "$dump"

# 사진은 DB 밖에 있으므로 따로 복사한다. 지운 사진도 남겨 두어 예전 덤프로 복원할 수 있게 한다
if [ -d "$MEDIA_DIR" ]; then
  if command -v rsync >/dev/null 2>&1; then
    rsync -a "$MEDIA_DIR/" "$BACKUP_DIR/media/" || notify_fail "사진 복사 실패"
  else
    cp -Rpn "$MEDIA_DIR/." "$BACKUP_DIR/media/" || notify_fail "사진 복사 실패"
  fi
fi

find "$BACKUP_DIR/db" -name 'gps-*.dump' -mtime +"$KEEP_DAYS" -delete
size="$(du -h "$dump" | cut -f1)"
log "완료: $(basename "$dump") ($size)"
