#!/usr/bin/env bash
# Download a backup from the Google Cloud Storage bucket, for scripts/restore.sh.
# Works on a new server or a PC without gcloud: only Docker, this repo, .env with
# BACKUP_GCS_BUCKET and the service account key (BACKUP_GCS_CREDENTIALS, default backup-sa.json).
#
#   scripts/fetch-backup.sh --list                     list the backups in the bucket (oldest first)
#   scripts/fetch-backup.sh                            download the latest backup to backups/
#   scripts/fetch-backup.sh mongo_20261211_173659.archive.gz      a specific frequent backup
#   scripts/fetch-backup.sh daily/mongo_20261204.archive.gz       a specific daily backup
#
# Prints the path of the downloaded file on the last line, e.g.:
#   scripts/restore.sh "$(scripts/fetch-backup.sh | tail -n1)"

set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."
# shellcheck source=_common.sh
source scripts/_common.sh

GCS_BUCKET=$(env_get BACKUP_GCS_BUCKET)
GCS_PREFIX=$(env_get BACKUP_GCS_PREFIX mongo)
DEST=$(env_get BACKUP_DIR backups)
if [[ -z $GCS_BUCKET ]]; then
    log "ERROR BACKUP_GCS_BUCKET is not set (in .env or the environment)"
    exit 1
fi
remote="gcs:$GCS_BUCKET/$GCS_PREFIX"

umask 077  # backups contain personal data: readable by the owner only
mkdir -p "$DEST"

# Names of the backups in the bucket, relative to the prefix, oldest first.
# The names start with the date and time, so sorting by name sorts by time.
list() {
    rclone_gcs "$DEST" ro lsf -R --files-only "$remote" \
        --include '/mongo_*.archive.gz' --include '/daily/mongo_*.archive.gz' | sort
}

case ${1:-} in
    --list)
        list
        exit 0 ;;
    -h|--help)
        sed -n '2,13p' "$0"; exit 0 ;;
    '')
        # Latest frequent backup; if there is none (e.g. older than the bucket keeps them),
        # the latest daily one.
        names=$(list)
        name=$(grep -v '^daily/' <<<"$names" | tail -n1 || true)
        [[ -n $name ]] || name=$(grep '^daily/' <<<"$names" | tail -n1 || true)
        if [[ -z $name ]]; then
            log "ERROR no backups found in gs://$GCS_BUCKET/$GCS_PREFIX"
            exit 1
        fi ;;
    *)
        name=$1
        if [[ ! $name =~ ^(daily/)?mongo_[0-9_]+\.archive\.gz$ ]]; then
            echo "Usage: $0 [--list | mongo_<time>.archive.gz | daily/mongo_<date>.archive.gz]" >&2
            exit 2
        fi ;;
esac

file="$DEST/$(basename "$name")"
log "downloading gs://$GCS_BUCKET/$GCS_PREFIX/$name"
rclone_gcs "$DEST" rw copyto "$remote/$name" "/data/$(basename "$name")" -q
chmod 600 "$file"   # rclone in the container ignores our umask
if ! gzip -t "$file" 2>/dev/null; then
    log "ERROR downloaded file is not a valid gzip archive: $file"
    exit 1
fi
log "OK $file ($(du -h "$file" | cut -f1)), restore with: scripts/restore.sh $file"
echo "$file"
