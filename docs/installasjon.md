# Installasjon

Ny server (UpCloud anbefales) eller reserve-PC, fra start. Tilbake til [README](../README.md).

## 1. Server

- Ubuntu 24.04 LTS.
- Brannmur hos skyleverandøren (ikke `ufw`: Docker åpner publiserte porter forbi den):
  - med HTTPS (anbefalt, se [https.md](https.md)): bare 22, 80 og 443 inn
  - uten HTTPS (f.eks. en testserver): 22 og 8080 inn
  - aldri API-portene (8082 og oppover) eller 27017

### Root eller egen bruker

Alt kan kjøres som `root` (standard på UpCloud), men en vanlig bruker i `docker`-gruppa er tryggere:
backup kan hentes til PC-en uten root-innlogging over ssh, og en feil i en kommando gjør mindre skade.
(`docker`-gruppa gir i praksis root-tilgang, men du slipper å gjøre alt som root.) Skriptene virker
begge veier. Kjør **alt**, inkludert crontab og timer, som samme bruker.

```Shell
# som root, én gang:
adduser sprint
usermod -aG sudo,docker sprint
mkdir -p /home/sprint/.ssh && cp ~/.ssh/authorized_keys /home/sprint/.ssh/
chown -R sprint:sprint /home/sprint/.ssh && chmod 700 /home/sprint/.ssh
```

Sjekk at `ssh sprint@<server>` virker i en ny terminal. Slå så av root-innlogging og passord i
`/etc/ssh/sshd_config` (`PermitRootLogin no`, `PasswordAuthentication no`) og kjør `sudo systemctl restart ssh`.

## 2. Docker og repoet

```Shell
sudo apt-get update
curl -sSL https://get.docker.com | sh
sudo usermod -aG docker $USER      # ikke nødvendig for root; logg ut og inn etterpå
git clone https://github.com/langrenn-sprint/deploy.git   # uten sudo: skriptene må kunne skrive i folderen
cd deploy
```

## 3. `.env`

Lag egne hemmeligheter for hver instans, aldri verdier fra eksempler. Alle variable er forklart i
[`.env.example`](../.env.example) og [miljovariabler.md](miljovariabler.md).

```Shell
cp .env.example .env && chmod 600 .env
sed -i "s|^JWT_SECRET=.*|JWT_SECRET=$(openssl rand -hex 32)|" .env
sed -i "s|^DB_PASSWORD=.*|DB_PASSWORD=$(openssl rand -hex 16)|" .env
sed -i "s|^FERNET_KEY=.*|FERNET_KEY=$(python3 -c 'import base64, os; print(base64.urlsafe_b64encode(os.urandom(32)).decode())')|" .env
vim .env   # ADMIN_PASSWORD fra passordhvelvet, INSTANCE_NAME, INSTANCE_ROLE, COMPOSE_PROFILES ...
```

- Verdier med spesialtegn (`$`, `)`, `&`, `!` ...) i enkle anførselstegn: `ADMIN_PASSWORD='...'`.
- `INSTANCE_NAME`/`INSTANCE_ROLE` vises i GUI-et: `production` på serveren, `standby` på en reserve.
- Bilder (integration-service) er valgfritt. Med `COMPOSE_PROFILES=integration` trengs også:
  ```Shell
  mkdir -p files    # mappa i LOCAL_PHOTO_DIRECTORY
  # kopier inn application_default_credentials.json (fra GCP/passordhvelvet)
  chmod 600 application_default_credentials.json
  ```
  Uten bilder: `COMPOSE_PROFILES=` (tom), og da trengs verken `files/` eller nøkkelfila.

## 4. Start

```Shell
touch error.log          # må finnes før første start, se drift.md "Feillogg"
scripts/check-env.sh     # skal ende med en OK-linje
docker compose pull
docker compose up -d
docker compose ps        # alle skal være "Up"
```

GUI-et svarer nå på port 8080 (`GUI_PORT`). Sett opp HTTPS før serveren tas i bruk: [https.md](https.md).

## 5. Backup og systemstatus

```Shell
mkdir -p backups
scripts/backup.sh                # skal gi en OK-linje
(crontab -l 2>/dev/null; echo "*/5 * * * * $(pwd)/scripts/backup.sh >> $(pwd)/backups/backup.log 2>&1") | crontab -
scripts/install-status-timer.sh  # oppdaterer systemsiden hvert 30. sekund
```

Sett også opp kopi av backup utenfor serveren (Google Cloud Storage) og slå på automatisk backup av
serveren hos UpCloud: [backup-og-restore.md](backup-og-restore.md).

## Reserve-PC

En lokal PC som kan ta over hvis serveren faller ut:

1. Steg 2–4 over, med `INSTANCE_ROLE=standby` og egne hemmeligheter (ikke kopi av `.env` fra serveren).
   Over vanlig http (lokalt nett): `SESSION_COOKIE_SECURE=false`.
2. Legg `backup-sa.json` og `BACKUP_GCS_BUCKET` i `.env`, så kan PC-en hente siste backup fra Google Cloud
   Storage med `scripts/fetch-backup.sh` når det trengs. Valgfritt: hent kopier til PC-en jevnlig, se
   [backup-og-restore.md](backup-og-restore.md#valgfritt-kopi-på-lokal-pc).
3. Ved behov: restore siste backup, se [backup-og-restore.md](backup-og-restore.md#restore).
