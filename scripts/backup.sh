#!/usr/bin/env bash
# Hot backup of MongoDB: no downtime, the database keeps running.
#
# Run on the VM from cron, e.g. every 5 minutes:
#   */5 * * * * /home/<user>/deploy/scripts/backup.sh >> /home/<user>/deploy/backups/backup.log 2>&1
#
# What it does:
#   1. mongodump --archive --gzip  ->  backups/mongo_YYYYmmdd_HHMMSS.archive.gz
#   2. keeps the latest dump of each day in backups/daily/mongo_YYYYmmdd.archive.gz
#   3. prunes dumps older than BACKUP_KEEP_HOURS (frequent) / BACKUP_KEEP_DAYS (daily)
#   4. if BACKUP_GCS_BUCKET is set: uploads new files to Google Cloud Storage (rclone)
#   5. updates status/system.json (read by the GUI, see scripts/status.sh)
# Skipped while backups are paused from the GUI's system page (control/backup.json, #23).
#
# If BACKUP_HEALTHCHECK_URL is set, every run pings it (dead man's switch, #12): a plain
# ping after a backup (or a skip because of a pause), <url>/fail with the ERROR line when
# something fails. No ping at all (cron not running, VM down, script hangs) also alerts.
#
# Settings (environment or .env):
#   BACKUP_DIR             default: backups
#   BACKUP_KEEP_HOURS      default: 48
#   BACKUP_KEEP_DAYS       default: 30
#   BACKUP_GCS_BUCKET      optional, e.g. langrenn-sprint-backup (must be a PRIVATE bucket)
#   BACKUP_GCS_PREFIX      default: mongo
#   BACKUP_GCS_CREDENTIALS service account key file with write access to the bucket
#                          default: backup-sa.json
#   BACKUP_HEALTHCHECK_URL optional, healthchecks.io ping URL, e.g. https://hc-ping.com/<uuid>
#                          (secret: anyone with it can report backups as fine)

set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."
# shellcheck source=_common.sh
source scripts/_common.sh

BACKUP_DIR=$(env_get BACKUP_DIR backups)
KEEP_HOURS=$(env_get BACKUP_KEEP_HOURS 48)
KEEP_DAYS=$(env_get BACKUP_KEEP_DAYS 30)
GCS_BUCKET=$(env_get BACKUP_GCS_BUCKET)
GCS_PREFIX=$(env_get BACKUP_GCS_PREFIX mongo)
HEALTHCHECK_URL=$(env_get BACKUP_HEALTHCHECK_URL)

umask 077  # dumps contain personal data: readable by the owner only
mkdir -p "$BACKUP_DIR/daily"
BACKUP_DIR=$(readlink -f "$BACKUP_DIR")

# Tell healthchecks.io how the run went: hc_ping ok|fail [message]. Only the log line is
# sent, never data from the database. A failing ping never fails the backup.
hc_ping() {
    [[ -n $HEALTHCHECK_URL ]] || return 0
    local url=${HEALTHCHECK_URL%/} out
    [[ $1 == fail ]] && url+=/fail
    if ! out=$(curl -fsS -m 10 --retry 3 --data-raw "${2:-}" "$url" 2>&1 >/dev/null); then
        log "WARNING healthcheck ping failed: ${out:-curl error}"  # curl does not print the URL
    fi
}

# Log an error, record it in status/system.json, alert and stop.
fail() {
    log "ERROR $*"
    scripts/status.sh backup-failed "$*" || log "ERROR could not update status/system.json"
    hc_ping fail "ERROR $*"
    exit 1
}

# Never run two backups at once (e.g. if one hangs longer than the cron interval).
exec 9>"$BACKUP_DIR/.lock"
if ! flock -n 9; then
    log "SKIP previous backup still running"
    exit 0
fi

# 0. Paused from the GUI? (an invalid control file never stops backups)
pause_line=$(python3 -I -c '
import json, sys
s = json.loads(sys.argv[1])
if s["active"]:
    print("SKIP backup paused by %s until %s" % (s["by"] or "?", s["until"] or "turned on again"))
elif s["error"]:
    print("WARNING " + s["error"])
' "$(backup_pause control/backup.json)")
if [[ $pause_line == SKIP* ]]; then
    log "$pause_line"
    scripts/status.sh || log "ERROR could not update status/system.json"
    hc_ping ok "$pause_line"  # a pause is deliberate: no alert
    exit 0
fi
[[ -z $pause_line ]] || log "$pause_line"

# 1. Dump
ts=$(date +%Y%m%d_%H%M%S)
file="$BACKUP_DIR/mongo_$ts.archive.gz"
tmp="$file.partial"
trap 'rm -f "$tmp"' EXIT

start=$SECONDS
mongo_tool mongodump --quiet --archive --gzip > "$tmp" || fail "mongodump failed"
gzip -t "$tmp" 2>/dev/null || fail "dump is not a valid gzip archive: $(basename "$tmp")"
mv "$tmp" "$file"
duration=$((SECONDS - start))
log "OK $(basename "$file") $(du -h "$file" | cut -f1) in ${duration}s"

# 2. Daily copy: always the latest dump of the day
cp -p "$file" "$BACKUP_DIR/daily/mongo_${ts%%_*}.archive.gz"

# 3. Prune
find "$BACKUP_DIR" -maxdepth 1 -name 'mongo_*.archive.gz' -mmin +$((KEEP_HOURS * 60)) -delete
find "$BACKUP_DIR" -maxdepth 1 -name 'mongo_*.partial' -mmin +60 -delete
find "$BACKUP_DIR/daily" -maxdepth 1 -name 'mongo_*.archive.gz' -mtime +"$KEEP_DAYS" -delete

# 4. Off-VM copy to Google Cloud Storage
upload=disabled
if [[ -n $GCS_BUCKET ]]; then
    # Only files from the last 24h are considered, so a GCS outage up to a day is
    # caught up automatically. Retention in the bucket: use a GCS lifecycle rule.
    if rclone_gcs "$BACKUP_DIR" ro copy /data "gcs:$GCS_BUCKET/$GCS_PREFIX" \
        --max-age 24h \
        --include '/mongo_*.archive.gz' --include '/daily/mongo_*.archive.gz' \
        -q; then
        log "OK uploaded to gs://$GCS_BUCKET/$GCS_PREFIX"
        upload=ok
    else
        log "ERROR upload to gs://$GCS_BUCKET/$GCS_PREFIX failed (local dump kept)"
        upload=failed
    fi
fi

# 5. Status for the GUI
scripts/status.sh backup-ok "$file" "$duration" "$upload" || log "ERROR could not update status/system.json"

# 6. Healthcheck
if [[ $upload == failed ]]; then
    hc_ping fail "ERROR upload to gs://$GCS_BUCKET/$GCS_PREFIX failed (local dump kept)"
    exit 1
fi
hc_ping ok "OK $(basename "$file") in ${duration}s, upload $upload"
