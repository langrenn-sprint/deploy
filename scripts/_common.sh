# Shared helpers for backup.sh and restore.sh. Source this file; do not run it.
# shellcheck shell=bash

log() { printf '%s %s\n' "$(date -Is)" "$*"; }

# env_file_keys [FILE]: names defined in FILE (default .env), one per line, with
# the same rules as compose: "export NAME=" and spaces around "=" are allowed.
# A quoted value that runs over several lines is followed to its closing quote, so
# its lines are not read as names; those names are printed again with a "+" in
# front (a multi-line value).
env_file_keys() {
    local file=${1:-.env}
    [[ -f $file ]] || return 0
    awk '
        q != "" {   # inside a quoted value: look for the closing quote
            rest = $0
            if (q == "\"") gsub(/\\./, "", rest)
            if (index(rest, q)) q = ""
            next
        }
        match($0, /^[ \t]*(export[ \t]+)?[A-Za-z_][A-Za-z0-9_]*[ \t]*=/) {
            head = substr($0, 1, RLENGTH); val = substr($0, RLENGTH + 1)
            sub(/^[ \t]*(export[ \t]+)?/, "", head); sub(/[ \t]*=$/, "", head)
            print head
            sub(/^[ \t]+/, "", val)
            c = substr(val, 1, 1)
            if (c == "\"" || c == "\047") {
                rest = substr(val, 2)
                if (c == "\"") gsub(/\\./, "", rest)
                if (!index(rest, c)) { q = c; print "+" head }
            }
        }
    ' "$file"
}

# Variables as docker compose resolves them for docker-compose.yml: the process
# environment over .env, with compose's own handling of quotes, escapes, inline
# comments and ${VAR} interpolation inside .env. --no-interpolate skips only
# docker-compose.yml, so a missing ${VAR:?} there does not stop the scripts.
# Loaded once when this file is sourced
# (every script cds to the repo root first). compose's error output is dropped:
# it can quote values from .env.
#
# compose prints one NAME=value per line, with line breaks in values as they are,
# so a value spanning several lines would be cut off, and a following line could
# look like another variable. Multi-line values are not supported: every line must
# be a variable from .env or the process environment, each only once. Otherwise the
# .env variables involved go into ENV_MULTILINE (names only).
declare -gA ENV_RESOLVED=()
export ENV_LOADED=false ENV_MULTILINE=''  # read by check-env.sh
env_load() {
    local out line key name prev='' env_keys proc_keys
    out=$(docker compose config --environment --no-interpolate 2>/dev/null) || return 1
    env_keys=" $(env_file_keys | tr '\n' ' ') "
    # names only: newlines in values become \001 so each variable is one line
    proc_keys=" $(env -0 | tr '\n\0' '\001\n' | sed 's/=.*//' | tr '\n' ' ') "
    ENV_RESOLVED=()
    ENV_MULTILINE=''
    for name in $env_keys; do
        [[ $name == +* ]] && ENV_MULTILINE+=" ${name#+} "
    done
    while IFS= read -r line; do
        key=${line%%=*}
        # COMPOSE_* are compose's own (it adds COMPOSE_PROJECT_NAME itself), and
        # DOCKER_CLI_PLUGIN_* are set by the docker CLI when it starts the compose
        # plugin (not in our process environment): always a variable of their own,
        # never part of the previous value. Sorted output puts DOCKER_CLI_PLUGIN_*
        # right after DB_USER, which made DB_USER look like a multi-line value.
        if [[ $line == *=* && -z ${ENV_RESOLVED[$key]+set} &&
            ($env_keys == *" $key "* || $proc_keys == *" $key "* ||
             $key == COMPOSE_* || $key == DOCKER_CLI_PLUGIN_*) ]]; then
            ENV_RESOLVED[$key]=${line#*=}
            prev=$key
            continue
        fi
        # Not a new variable: part of the previous value, or a repeated name.
        for name in "$prev" "$key"; do
            [[ $env_keys == *" $name "* && $ENV_MULTILINE != *" $name "* ]] && ENV_MULTILINE+=" $name "
        done
    done <<<"$out"
    ENV_MULTILINE=$(tr -s ' ' '\n' <<<"$ENV_MULTILINE" | sed '/^$/d' | sort -u | paste -sd' ' -)
    ENV_LOADED=true
}
env_load || log "ERROR docker compose could not read .env or docker-compose.yml (run: docker compose config -q)"
[[ -z $ENV_MULTILINE ]] || log "WARNING .env has values spanning several lines ($ENV_MULTILINE), values may be wrong"

# env_get KEY [DEFAULT]: resolved value of KEY, else DEFAULT.
env_get() {
    local val=${ENV_RESOLVED[$1]:-}
    printf '%s' "${val:-${2:-}}"
}

# mongo_tool <tool> [args...]: run mongodump or mongorestore
# in the running mongodb container, logged in as the root user.
# The password goes into a temporary config file inside the container, so it never
# appears on a command line (visible to anyone running `ps` on the VM).
# stdin and stdout go through to the tool, so archives can be piped in and out.
mongo_tool() {
    # shellcheck disable=SC2016  # expanded inside the container, not here
    local inner='
set -e
umask 077
cfg=$(mktemp)
trap "rm -f \"$cfg\"" EXIT
pw=$(printf "%s" "$MONGO_INITDB_ROOT_PASSWORD" | sed "s/'"'"'/'"''"'/g")
printf "password: '"'"'%s'"'"'\n" "$pw" > "$cfg"
tool=$1; shift
"$tool" --config "$cfg" --username "$MONGO_INITDB_ROOT_USERNAME" --authenticationDatabase admin "$@"
'
    docker compose exec -T mongodb sh -c "$inner" sh "$@"
}

# mongo_eval <js> [docker compose exec options...]: run JavaScript in mongosh inside the
# mongodb container. `c` is an authenticated connection to the admin database.
# Credentials are read from the container's environment, never from a command line.
# Extra arguments go to `docker compose exec`, e.g. -e NAME=value to pass values to the
# script (read them with process.env.NAME).
mongo_eval() {
    local js=$1; shift
    docker compose exec -T "$@" mongodb mongosh --nodb --quiet --eval "
const c = connect('mongodb://127.0.0.1:27017/admin');
c.auth(process.env.MONGO_INITDB_ROOT_USERNAME, process.env.MONGO_INITDB_ROOT_PASSWORD);
$js"
}

# backup_pause [FILE]: print the backup pause as one line of JSON:
#   {"active": bool, "by": ..., "at": ..., "until": ..., "error": message or null}
# FILE (default control/backup.json) is written by the GUI's system page (issue #23).
# Missing file = no pause. An invalid file never stops backups: active false + error.
backup_pause() {
    python3 -I - "${1:-control/backup.json}" <<'PY'
import datetime, json, sys

path = sys.argv[1]
state = {"active": False, "by": None, "at": None, "until": None, "error": None}

def when(value, field):
    if value is None:
        return None
    t = datetime.datetime.fromisoformat(str(value))
    if t.tzinfo is None:
        raise ValueError(f"{field} has no time zone")
    return t

try:
    with open(path) as f:
        data = json.load(f)
    if not isinstance(data, dict) or not isinstance(data.get("paused", False), bool):
        raise ValueError('expected an object with "paused": true/false')
    until = when(data.get("until"), "until")
    when(data.get("at"), "at")
    now = datetime.datetime.now(datetime.timezone.utc)
    state.update(by=data.get("by"), at=data.get("at"), until=data.get("until"),
                 active=data.get("paused", False) and (until is None or until > now))
except FileNotFoundError:
    pass
except (OSError, ValueError, TypeError) as e:
    state["error"] = f"{path} is invalid, backups continue: {e}"
print(json.dumps(state))
PY
}

# rclone_gcs <host_dir> <ro|rw> <rclone args...>: run rclone (in a container) against the
# backup bucket as remote "gcs:", with <host_dir> mounted at /data. Authenticates with the
# service account key BACKUP_GCS_CREDENTIALS (default backup-sa.json). Used by backup.sh
# (upload) and fetch-backup.sh (list/download). Runs as the calling user, so downloaded
# files are owned by them.
rclone_gcs() {
    local dir=$1 mode=$2; shift 2
    local creds; creds=$(env_get BACKUP_GCS_CREDENTIALS backup-sa.json)
    if [[ ! -f $creds ]]; then
        log "ERROR BACKUP_GCS_CREDENTIALS file not found: $creds"
        return 1
    fi
    docker run --rm --user "$(id -u):$(id -g)" \
        -v "$(readlink -f "$dir"):/data:$mode" \
        -v "$(readlink -f "$creds"):/creds.json:ro" \
        -e RCLONE_CONFIG_GCS_TYPE="${BACKUP_RCLONE_TYPE:-google cloud storage}" \
        -e RCLONE_CONFIG_GCS_SERVICE_ACCOUNT_FILE=/creds.json \
        -e RCLONE_CONFIG_GCS_BUCKET_POLICY_ONLY=true \
        -e RCLONE_CONFIG=/dev/null \
        "$(env_get BACKUP_RCLONE_IMAGE rclone/rclone:latest)" "$@"
}
