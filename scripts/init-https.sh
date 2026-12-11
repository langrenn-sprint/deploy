#!/usr/bin/env bash
# First Let's Encrypt certificate for the nginx container (profile "https", see docs/https.md).
# Run once on the server, in the deploy folder, after DNS points to the server:
#
#   scripts/init-https.sh            # real certificate
#   scripts/init-https.sh --staging  # test certificate (not trusted by browsers, no rate limit)
#
# nginx will not start without a certificate, so this script
#   1. creates a temporary self-signed certificate and starts nginx with it,
#   2. replaces it with a certificate from Let's Encrypt (certbot --webroot via nginx on port 80),
#   3. reloads nginx.
# After that the certbot service renews it by itself. Running it again when a real
# certificate exists does nothing (use --force to get a new one).
#
# Settings (.env): PUBLIC_HOSTNAME (required), CERTBOT_EMAIL (optional, expiry warnings
# from Let's Encrypt), COMPOSE_PROFILES must include https.

set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/.."
# shellcheck source=_common.sh
source scripts/_common.sh

staging=() force=false
for arg in "$@"; do
    case $arg in
        --staging) staging=(--staging) ;;
        --force) force=true ;;
        *) echo "Usage: $0 [--staging] [--force]" >&2; exit 2 ;;
    esac
done

host=$(env_get PUBLIC_HOSTNAME)
email=$(env_get CERTBOT_EMAIL)
[[ -n $host ]] || { log "ERROR PUBLIC_HOSTNAME is not set in .env"; exit 1; }
docker compose config --services | grep -qx nginx ||
    { log "ERROR the https profile is not on: add https to COMPOSE_PROFILES in .env"; exit 1; }

conf=certbot/conf
live=$conf/live/$host
if [[ -f $conf/renewal/$host.conf ]] && ! $force; then
    log "OK certificate for $host exists (certbot renews it). Use --force for a new one."
    exit 0
fi

ip=$(getent ahostsv4 "$host" | awk 'NR == 1 { print $1 }')
[[ -n $ip ]] || { log "ERROR $host does not resolve: point DNS to the server first"; exit 1; }
log "$host resolves to $ip"

# Self-signed certificate, valid 30 days: lets nginx start without a real one.
temp_cert() {
    mkdir -p "$live"
    openssl req -x509 -nodes -newkey rsa:2048 -days 30 -subj "/CN=$host" \
        -keyout "$live/privkey.pem" -out "$live/fullchain.pem" 2>/dev/null
    log "temporary self-signed certificate in $live"
}

# 1. Temporary certificate, so nginx can start and answer the challenge on port 80.
mkdir -p certbot/www
[[ -f $live/fullchain.pem ]] || temp_cert
docker compose up -d --no-deps nginx   # the GUI does not have to run for this
docker compose exec -T nginx nginx -s reload

# 2. The real certificate. certbot refuses to write into a live folder it does not
#    manage, so the temporary one goes first (nginx keeps it loaded until the reload).
if [[ ! -f $conf/renewal/$host.conf ]]; then
    rm -rf "$live"
fi
if [[ -n $email ]]; then account=(--email "$email"); else account=(--register-unsafely-without-email); fi
docker compose run --rm --entrypoint certbot certbot certonly \
    --webroot -w /var/www/certbot -d "$host" --cert-name "$host" \
    "${account[@]}" --agree-tos --non-interactive --force-renewal "${staging[@]}" || {
    # Put a temporary certificate back, so nginx still starts after a restart.
    [[ -f $live/fullchain.pem ]] || temp_cert
    log "ERROR certbot failed: is port 80 open in the firewall and does DNS point to this server? Run again when fixed."
    exit 1
}

# 3. Use it, and start the renewal service.
docker compose exec -T nginx nginx -s reload
docker compose up -d certbot
log "OK https://$host has a certificate${staging:+ (staging: not trusted by browsers, run again without --staging)}"
