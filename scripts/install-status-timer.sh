#!/usr/bin/env bash
# Install a systemd timer that runs scripts/status.sh every N seconds, so the GUI's
# system page stays fresh between backups. Run on the VM as the user that runs the deploy:
#   - normal user (in the docker group): a systemd *user* timer; sudo once for "linger"
#   - root: a system timer in /etc/systemd/system
#
#   scripts/install-status-timer.sh          # every 30 seconds
#   scripts/install-status-timer.sh 15       # every 15 seconds
#   scripts/install-status-timer.sh --remove
#
# Check:  systemctl [--user] list-timers langrenn-status.timer    (--user unless root)
# Logs:   journalctl [--user] -u langrenn-status.service

set -euo pipefail

repo=$(readlink -f "$(dirname "$(readlink -f "$0")")/..")
name=langrenn-status
if [[ $EUID -eq 0 ]]; then
    unit_dir=${UNIT_DIR:-/etc/systemd/system}
    sctl=(systemctl)
else
    unit_dir=${UNIT_DIR:-$HOME/.config/systemd/user}
    sctl=(systemctl --user)
fi

if [[ ${1:-} == --remove ]]; then
    "${sctl[@]}" disable --now "$name.timer" 2>/dev/null || true
    rm -f "$unit_dir/$name.service" "$unit_dir/$name.timer"
    "${sctl[@]}" daemon-reload
    echo "Removed $name.timer"
    exit 0
fi

interval=${1:-30}
if ! [[ $interval =~ ^[0-9]+$ ]] || ((interval < 5)); then
    echo "Usage: $0 [seconds >= 5] | --remove" >&2
    exit 2
fi

mkdir -p "$unit_dir"
cat > "$unit_dir/$name.service" <<EOF
[Unit]
Description=langrenn-sprint: refresh status/system.json for the GUI system page

[Service]
Type=oneshot
ExecStart=$repo/scripts/status.sh
EOF

cat > "$unit_dir/$name.timer" <<EOF
[Unit]
Description=langrenn-sprint: refresh status/system.json every ${interval}s

[Timer]
OnBootSec=${interval}s
OnUnitActiveSec=${interval}s
AccuracySec=1s

[Install]
WantedBy=timers.target
EOF

[[ -n ${UNIT_DIR:-} ]] && { echo "Wrote units to $unit_dir (not enabled)"; exit 0; }

# User timers only: keep them running after logout and across reboots.
if [[ $EUID -ne 0 && $(loginctl show-user "$USER" --property=Linger --value 2>/dev/null) != yes ]]; then
    echo "Enabling linger for $USER (needs sudo once) ..."
    sudo loginctl enable-linger "$USER"
fi

"${sctl[@]}" daemon-reload
"${sctl[@]}" enable --now "$name.timer"
"${sctl[@]}" list-timers "$name.timer" --no-pager
