# deploy

Runtime repository for langrenn-sprint som starter opp alle tjenester, frontend og backend

## Slik går du fram for å kjøre dette lokalt eller på en skytjeneste (UpCloud er anbefalt)
1. Sette opp virtuell server - ubuntu 24.04 LTS
2. Networking: Open up port 8080 for incoming traffic from any * incoming source.
   (Med Caddy foran trengs bare 22, 80 og 443; se [Alternativ: HTTPS med Caddy](#alternativ-https-med-caddy-enklere).)
3. kommandoer for å innstallere containere (kan trolig optimaliseres - trenger ikke alt dette)

```Shell
sudo apt-get update

curl -sSL https://get.docker.com | sh
git clone https://github.com/langrenn-sprint/deploy.git # uten sudo: backup- og status-skriptene må kunne skrive i folderen
cd deploy
sudo usermod -aG docker $USER #deretter logge ut og inn igjen
# secrets og konfigurasjon, se "Miljøvariable"
cp .env.example .env && chmod 600 .env
# lag egne hemmeligheter for denne instansen, aldri bruk verdier fra eksempler:
sed -i "s|^JWT_SECRET=.*|JWT_SECRET=$(openssl rand -hex 32)|" .env
sed -i "s|^DB_PASSWORD=.*|DB_PASSWORD=$(openssl rand -hex 16)|" .env
sed -i "s|^FERNET_KEY=.*|FERNET_KEY=$(python3 -c 'import base64, os; print(base64.urlsafe_b64encode(os.urandom(32)).decode())')|" .env
vim .env  # ADMIN_PASSWORD fra passordhvelvet, INSTANCE_NAME/INSTANCE_ROLE, osv.
# verdier med spesialtegn ($, ), &, ! ...) i enkle anførselstegn: ADMIN_PASSWORD='...'
# (ellers feiler "source .env" under; doble anførselstegn tolker $)
# kopier inn application_default_credentials.json (GOOGLE_APPLICATION_CREDENTIALS), chmod 600
touch error.log  # tjenestene skriver feil hit; filen må finnes før første start, se "Feillogg"
scripts/check-env.sh  # skal gi en OK-linje
set -a
source .env
set +a
docker compose pull
docker compose up -d
# integration-service (bilder til Google Cloud Storage) er valgfri: den starter bare med
# COMPOSE_PROFILES=integration i .env (slik .env.example har det). Tom verdi: uten bilder,
# og da trengs ikke ./files og application_default_credentials.json.
```

4. Backup og systemstatus (på VM-en, i deploy-folderen). Detaljer under [Backup](#backup-uten-nedetid).

```Shell
# i .env: navn og rolle som vises i GUI-et
#   INSTANCE_NAME="UpCloud prod"
#   INSTANCE_ROLE=production
mkdir -p backups
scripts/backup.sh                # test: skal gi en OK-linje
# legg inn cron-jobben for brukeren du er logget inn som (root eller vanlig bruker), med riktig sti:
(crontab -l 2>/dev/null; echo "*/5 * * * * $(pwd)/scripts/backup.sh >> $(pwd)/backups/backup.log 2>&1") | crontab -
scripts/install-status-timer.sh  # oppdaterer systemsiden hvert 30. sekund
```

   Kjør alt som **samme bruker som kjører løsningen**. På UpCloud er det ofte `root`, og da er det roots crontab og en system-timer som gjelder. Se [Backup](#backup-uten-nedetid).

   Valgfritt, men anbefalt: kopi av backup til GCS (`BACKUP_GCS_BUCKET` i `.env`, se [Backup](#backup-uten-nedetid)) og automatisk backup av serveren hos UpCloud.

5. På lokal PC (reserve): hent backupene fra VM-en med `scripts/pull-backups.sh` fra cron, og sett `INSTANCE_ROLE=standby` i `.env` hvis PC-en skal kjøre løsningen etter en restore. Se [Backup](#backup-uten-nedetid).

## Tilgang til Google storage bucket (lokasjon til secrets file må ligge i .env GOOGLE_APPLICATION_CREDENTIALS)

Set upp application default credentials: https://cloud.google.com/docs/authentication/provide-credentials-adc#how-to

```Bruk vim eller Shell. Kommandoer hvis du skal laste filen opp på en Azure virtuell server
ssh -i sprint_key.pem user@myserver.com
scp -i key.pem -r application_default_credentials.json user@20.251.168.187:/home/user/github/deploy/.
Tips: chmod 700 på nøkkelen
```

## Virtual env if required
python3.13 -m venv .venv
source .venv/bin/activate

## Starte opp containere

Når du har logga inn på serveren, gå til folderen der docker compose filen ligger og kjør følgende kommandoer:

```Filhåndtering - lage bind-mounts som stemmer med referansene i docker compose filen og sikre at alle har tilgang
mkdir files
sudo chmod -R 777 files


Starte opp minimum alle services
```Shell
docker compose pull && docker compose up -d # Henter siste versjon av containere og starter dem
docker compose up -d event-service-gui # bare GUI-et og tjenestene det trenger (depends_on)

```

## Utviklingsmodus (lokal kode, hot reload)

`docker-compose.dev.yml` bygger tjenestene fra de lokale repoene ved siden av `deploy/` og monterer kildekoden inn i containerne. Bare for utvikling, ikke på server.

```Shell
docker compose -f docker-compose.yml -f docker-compose.dev.yml up --build
```

Eller legg `COMPOSE_FILE=docker-compose.yml:docker-compose.dev.yml` i `.env`, så holder `docker compose up --build`.

- API-tjenestene (event, race, photo, competition-format, user) og event-service-gui starter på nytt automatisk ved endringer i koden. Endringer i templates i GUI-et vises uten omstart.
- integration-service har ikke automatisk omstart: `docker compose restart integration-service`.
- Etter endringer i avhengigheter (`pyproject.toml`/`uv.lock`): kjør på nytt med `--build`.
- Dev-imagene heter `<tjeneste>:dev` og erstatter ikke `ghcr.io/...:latest`.

## Overgang fra result-service-gui (én GUI)

result-service-gui er slått sammen med event-service-gui (langrenn-sprint/event-service-gui#227), og
repoet er arkivert. Resultater, live, startlister, tidtaking og bilder ligger nå i event-service-gui, og
`docker-compose.yml` har ikke lenger tjenesten `result-service-gui` (port 8090).

På instanser som er satt opp før dette:

```Shell
git pull
docker compose pull event-service-gui
docker compose up -d --remove-orphans   # starter event-service-gui på nytt og stopper result-service-gui
```

- **nginx:** trafikk på port 443 gikk til result-service-gui på port 8090. Den må nå gå til
  event-service-gui (port 8081 på instanser med https, se "Sette opp DNS og SSL"). Ellers gir
  nettsiden på port 443 feil (502 fra nginx), fordi ingenting svarer på port 8090. Port 8080, som
  gikk til event-service-gui, skal nå sende videre til https på port 443 (samme sted).
- **Lenker og bokmerker** til resultat-GUI-et (f.eks. `/live?event_id=…` og `/resultat?event_id=…`)
  har samme sti i event-service-gui, så de virker når nginx peker dit.

## Oppdatere én tjeneste til nytt image

Eksempel med `event-service-gui`; det samme gjelder alle tjenester. De andre tjenestene fortsetter å kjøre.
Tjenesten er nede noen sekunder under restart, så unngå dette midt i et løp.

**Nytt image fra CI** (etter merge til main publiseres `ghcr.io/langrenn-sprint/<tjeneste>:latest`):

```Shell
gh run list -R langrenn-sprint/event-service-gui --limit 1   # vent til bygget er ferdig
docker compose pull event-service-gui
docker compose up -d event-service-gui    # lager ny container bare hvis imaget er endret
```

**Lokalt bygd image** (test av egen kode før merge). Bygg med samme navn som i `docker-compose.yml`:

```Shell
cd ~/src/langrenn-sprint/event-service-gui
docker build -t ghcr.io/langrenn-sprint/event-service-gui:latest .
cd ~/src/langrenn-sprint/deploy
docker compose up -d event-service-gui    # ikke kjør pull: det overskriver det lokale imaget
```

Neste `docker compose pull` henter versjonen fra ghcr igjen.

Sjekk resultatet:

```Shell
docker compose ps event-service-gui       # "Up X seconds"
docker compose images event-service-gui   # image-ID og når det ble bygd
docker compose logs -f event-service-gui  # feil ved oppstart
scripts/status.sh                         # oppdaterer systemsiden med nytt image med en gang
```

## Sette opp DNS og SSL (Https) 
Hint: bruk copilot for å få CLI kommandoer
1. DNS entry settes opp hos ISP. Må peke på en public IP på serveren.
2. Installer nginx reverse proxy på serveren
3. Generere sertifikat med certbot
4. Lag Nginx Configuration Filer med følgende config:
   HTTP trafikk på port 80 (default) skal sendes til port 443 (tvinge HTTPS)
   Trafikk på port 443 skal sendes til backend på port 8081 (event-service-gui - tjenesten)
   Port 8080 (den gamle adressen til event-service-gui) skal sende videre (redirect) til https på
   port 443 med samme sti, så gamle lenker virker. Ikke send den rett til backend på port 8081: kommer
   forespørselen over http, sender ikke nettleseren sesjons-cookien med `SESSION_COOKIE_SECURE=true`,
   og innlogging virker ikke (se `SESSION_COOKIE_SECURE` under). Behold `listen`-linjen som den er
   (med `ssl` og sertifikat hvis porten bruker https), og bytt ut `proxy_pass` med:
   ```nginx
   return 301 https://$host$request_uri;
   ```
5. Valider config og restart Nginx
6. Sett `GUI_PORT=8081` i `.env`, så event-service-gui kjører på port 8081 (ikke 8080). Hold 8081
   stengt i brannmuren hos skyleverandøren (Docker åpner publiserte porter forbi `ufw`), så GUI-et
   bare nås via nginx. Uten denne får event-service-gui ikke startet («failed to bind host port
   0.0.0.0:8080/tcp: address already in use»), fordi nginx allerede lytter på 8080.
7. Sett `SESSION_COOKIE_SECURE=true` i `.env` og kjør `docker compose up -d event-service-gui`

## Alternativ: HTTPS med Caddy (enklere)
[Caddy](https://caddyserver.com/) er en reverse proxy som henter og fornyer sertifikat fra Let's Encrypt
selv, og sender http videre til https. Ingen certbot og ingen egen nginx-config. Brukt på en testserver
hos UpCloud (Ubuntu); stegene er de samme andre steder.

1. **Egen bruker, ikke root.** Kjør løsningen som en vanlig bruker med `sudo` og `docker`
   (gruppa `docker` gir i praksis root-tilgang, men du slipper å gjøre alt som root):
   ```Shell
   # som root, én gang:
   adduser sprint
   usermod -aG sudo,docker sprint
   mkdir -p /home/sprint/.ssh && cp ~/.ssh/authorized_keys /home/sprint/.ssh/
   chown -R sprint:sprint /home/sprint/.ssh && chmod 700 /home/sprint/.ssh
   ```
   Sjekk at `ssh sprint@<server>` virker i en ny terminal før du går videre. Slå så av root-innlogging
   og passord i `/etc/ssh/sshd_config` (`PermitRootLogin no`, `PasswordAuthentication no`) og kjør
   `sudo systemctl restart ssh`. Sett opp løsningen som beskrevet øverst, som denne brukeren.
2. **DNS-navn.** Let's Encrypt utsteder ikke sertifikat for en ren IP-adresse. Bruk et eget domene (A-record
   til serverens IP), eller for en testserver et [sslip.io](https://sslip.io)-navn: `145-225-77-18.sslip.io`
   peker til `145.225.77.18` uten oppsett. Sjekk med `getent ahostsv4 <navn>` (bare `getent hosts` kan
   vise ingenting når serveren har IPv6, fordi den spør etter IPv6-adresser først).
3. **Brannmur.** Docker åpner publiserte porter forbi `ufw`, så bruk brannmuren hos UpCloud
   (serveren → Firewall → Public Firewall). **Legg inn reglene før du slår den på**, ellers stenger
   standardregelen «Drop all» også ssh:
   - Innkommende, Accept, TCP, mål-port **22** (ssh), **80** (sertifikat og videresending) og **443** (https).
   - Standardregel innkommende: Drop all. Utgående: Accept all.
   - Ikke åpne 8080 eller API-portene (8082 og oppover): GUI-et nås bare via Caddy.
   - Slå på (Status → Enabled) mens ssh-økta fortsatt er åpen, og sjekk at en ny ssh-innlogging virker.
4. **Caddy.**
   ```Shell
   sudo apt update && sudo apt install -y caddy
   sudo nano /etc/caddy/Caddyfile
   ```
   Erstatt innholdet med (bytt ut navnet):
   ```
   145-225-77-18.sslip.io {
       reverse_proxy 127.0.0.1:8080
   }
   ```
   ```Shell
   sudo systemctl reload caddy
   sudo journalctl -u caddy -n 30 --no-pager   # se etter "certificate obtained successfully"
   ```
   Advarselen «no OCSP stapling» er ufarlig (Let's Encrypt har sluttet med OCSP). Caddy slår på HTTP/3
   (UDP 443); uten en brannmurregel for UDP 443 bruker nettleseren vanlig https over TCP.
5. **Sesjons-cookien bare over https.** Sett `SESSION_COOKIE_SECURE=true` i `.env`, og kjør:
   ```Shell
   set -a; source .env; set +a
   docker compose up -d event-service-gui
   ```
6. **Sjekk.** `https://<navn>` viser GUI-et og innlogging virker; `curl -I http://<navn>` sender videre til
   `https://`; `http://<server-ip>:8080` svarer ikke utenfra. Sender innloggingen deg tilbake til
   innloggingssiden, har GUI-et ikke fått med seg innstillingen:
   `docker compose exec event-service-gui env | grep SESSION_COOKIE_SECURE`.

Bytter du senere fra sslip.io til eget domene: pek domenet til serverens IP, bytt navnet i `Caddyfile`
og kjør `sudo systemctl reload caddy`. Caddy henter nytt sertifikat selv.

## Monitorere logger

Gå til folderen der docker compose filen ligger og kjør følgende kommando:

```Shell
docker compose logs -f
```

## Stoppe containere

Følgende kommando stopper alle services:

```Shell
docker compose stop
```

Følgende kommando stopper og fjerner containere:

```Shell
docker stop $(docker ps -q)
docker rm $(docker ps -aq)
docker compose down
```

## slette images og containere

```Shell
docker system prune -a --volumes
```

## Feillogg
event-service-gui og integration-service skriver feil til `error.log` i deploy-folderen (bind-mount i `docker-compose.yml`). Filen må finnes før første `docker compose up`, ellers stopper `docker compose up` med `bind source path does not exist` (`create_host_path: false` i `docker-compose.yml`; uten den ville Docker laget en tom *mappe* med navnet `error.log`). Lag den med `touch error.log`, som i oppsettet over.

Filen er ikke i git (`.gitignore`), fordi loggen kan inneholde personopplysninger, f.eks. navn og brukernavn. Den skal ikke sjekkes inn.

**Instanser satt opp før dette:** `error.log` lå i git før, og har lokale endringer, så `git pull` stopper. Flytt loggen til side mens du henter, så beholdes innholdet og tjenestene skriver videre uten omstart:

```Shell
mv error.log error.log.keep
git checkout -- error.log
git pull
mv error.log.keep error.log
```

## Miljøvariable

Du må sette opp ei `.env` fil med miljøvariable. Mal med alle variable: [`.env.example`](.env.example).

```Shell
cp .env.example .env && chmod 600 .env   # fyll inn, se "Slik går du fram" over
scripts/check-env.sh                     # sjekk: skal gi en OK-linje
```

`.env` er ikke i git og tas ikke med i backupene: den inneholder alle hemmelighetene. En ny instans
eller reserveinstans trenger ikke en kopi av `.env` fra produksjon:

- `JWT_SECRET`, `FERNET_KEY`: lag nye (alle må logge inn på nytt, det skjer uansett ved bytte av instans).
- `DB_USER`, `DB_PASSWORD`: lag nye, brukerne i databasen restores ikke (se [Restore](#restore)).
- `ADMIN_PASSWORD` og `application_default_credentials.json`: hentes fra passordhvelvet / GCP, ikke fra backup.

`scripts/check-env.sh` sjekker at alle variable som `docker-compose.yml` trenger er satt, at hemmeligheter
ikke er plassholdere eller eksempelverdier, at `FERNET_KEY` er gyldig, at filer og mapper som mountes finnes,
og at `.env` bare kan leses av eieren. Den viser bare navn, aldri verdier. `restore.sh` kjører den først.
Legges det til en ny variabel i `docker-compose.yml`, skal den også inn i `.env.example`.

`docker compose up` stopper også selv på det verste, uten `check-env.sh`:
- påkrevde variable står som `${VAR:?}` i `docker-compose.yml`; mangler en eller er tom, stopper compose med
  `required variable VAR is missing a value` (bare den første, `check-env.sh` viser alle)
- bind-mounts har `create_host_path: false`; mangler filen eller mappen, stopper compose med
  `bind source path does not exist` i stedet for å lage en tom mappe
- nye påkrevde variable skrives `${VAR:?}`, og nye bind-mounts får `create_host_path: false`
  (mapper legges også i `DIR_MOUNTS` i `check-env.sh`)

Skal en variabel kunne mangle, f.eks. `GOOGLE_*` på en lokal PC uten integration-service, gi den en
standardverdi i `docker-compose.yml` i stedet for `:?`. Da sjekker verken compose eller `check-env.sh` den:
- `${VAR:-}`: tom hvis den mangler
- `${VAR:-verdi}`: `verdi` hvis den mangler, f.eks. `${LOGGING_LEVEL:-INFO}`

Endre alle steder variabelen brukes; står den med `:?` ett sted, er den fortsatt påkrevd.
Compose sjekker alle tjenester, også når du bare starter noen (`docker compose up mongodb` stopper
også hvis `GOOGLE_STORAGE_SERVER` mangler). Vil du ikke endre filen, sett variabelen til en uviktig
verdi i `.env`, f.eks. `GOOGLE_STORAGE_SERVER=unused`: compose krever bare at den ikke er tom.

**`FERNET_KEY`** krypterer sesjons-cookien i GUI-et. Lag en egen nøkkel for hver instans, og del den aldri
(ikke i git, ikke i README). En nøkkel som har stått i koden eller her er offentlig: da kan hvem som helst
lage en gyldig innlogging-cookie. Ny nøkkel logger ut alle én gang.

Ny instans: lag nøkkelen og legg den rett inn i `.env`:

```Shell
sed -i "s|^FERNET_KEY=.*|FERNET_KEY=$(python3 -c 'import base64, os; print(base64.urlsafe_b64encode(os.urandom(32)).decode())')|" .env
```

Bytte nøkkel på en instans som kjører (gjør det utenom løp, alle logges ut én gang):

```Shell
# 1. lag ny nøkkel
python3 -c 'import base64, os; print(base64.urlsafe_b64encode(os.urandom(32)).decode())'
# 2. erstatt verdien i .env:  FERNET_KEY=<ny nøkkel>
vim .env
# 3. sjekk at den er gyldig; mangler den, starter ikke GUI-et
scripts/check-env.sh
# 4. start GUI-et på nytt med ny nøkkel
docker compose up -d event-service-gui
```

**`JWT_EXP_DELTA_SECONDS`** er hvor lenge et token gjelder. GUI-et fornyer tokenet når halve levetiden
har gått, så en aktiv bruker holdes innlogget. En innlogging uten aktivitet utløper etter denne tiden.
3600 (1 time) er passe. Etter endring: `docker compose up -d user-service` (gjelder nye token).

**`JWT_MAX_SESSION_SECONDS`** er maks lengde på en innlogging, regnet fra innlogging med passord. Etter
dette avviser user-service fornyelse, og brukeren må logge inn på nytt. GUI-et bruker samme verdi som
levetid (`max_age`) på sesjons-cookien, så innloggingen overlever at nettleseren lukkes. Standard 86400
(24 t). Etter endring: `docker compose up -d user-service event-service-gui`.

**`SESSION_COOKIE_SECURE`** gjør at nettleseren bare sender sesjons-cookien over https. Sett `true` på
instanser der GUI-et nås via https (nginx med sertifikat, se "Sette opp DNS og SSL"). La den være
`false` (standard) på instanser som brukes over vanlig http, f.eks. en reserve-PC på lokalt nett: med
`true` der lagrer ikke nettleseren cookien, og innlogging virker ikke (ingen feilmelding, man havner
bare på innloggingssiden igjen). Etter endring: `docker compose up -d event-service-gui`.

## Backup (uten nedetid)

Databasen tas backup av mens alt kjører, med `mongodump`. Det gir én komprimert fil per backup
som kan restores på en ny VM eller på en lokal PC. Backup-filene inneholder personopplysninger (GDPR):
de skal aldri i git, og bucketen i GCS skal være privat.

Skript i `scripts/`:

| Skript | Kjøres på | Hva |
| --- | --- | --- |
| `backup.sh` | VM (cron) | Dump til `backups/`, siste dump per dag i `backups/daily/`, rydder gamle filer, laster opp til GCS |
| `pull-backups.sh` | Lokal PC (cron) | Henter `backups/` fra VM-en med rsync over ssh |
| `restore.sh` | VM / ny VM / lokal PC | Restorer en dump inn i `mongodb`-tjenesten |
| `check-env.sh` | VM / ny VM / lokal PC, `restore.sh` | Sjekker `.env` (se [Miljøvariable](#miljøvariable)) |
| `status.sh` | systemd-timer, `backup.sh`, `restore.sh` | Skriver `status/system.json` som GUI-et viser |
| `install-status-timer.sh` | VM (én gang) | Installerer timer som kjører `status.sh` hvert 30. sekund |

### 1. Backup på VM-en hvert 5. minutt

Kjør i deploy-folderen, som den brukeren som kjører løsningen (ofte `root` på UpCloud):

```Shell
mkdir -p backups
(crontab -l 2>/dev/null; echo "*/5 * * * * $(pwd)/scripts/backup.sh >> $(pwd)/backups/backup.log 2>&1") | crontab -
crontab -l          # sjekk: linja skal vise den faktiske stien til deploy-folderen
```

Eller `crontab -e` og legg inn linja for hånd, med full sti (f.eks. `/root/deploy/...` hvis repoet ligger under root).

Sjekk at det virker etter 5 minutter: `tail backups/backup.log`. Hver linje viser filstørrelse og hvor lang tid dumpen tok.

`backup.log` lages av cron-linja (`>> …/backup.log`), ikke av skriptet. **Finnes ikke fila, har jobben aldri kjørt:**

1. `crontab -l` viser ikke linja: den er ikke lagt inn, eller lagt inn for en annen bruker (`sudo crontab -e` gir roots crontab, `crontab -e` som vanlig bruker gir brukerens).
2. Stien i linja finnes ikke på serveren (eksempelet `/home/<user>/deploy` er ikke riktig når repoet ligger et annet sted).
3. `backups/` mangler eller eies av en annen bruker. Da kan ikke loggfila lages, og skriptet starter aldri. Se `journalctl -u cron --since today`; meldingen `(CRON) info (No MTA installed, discarding output)` betyr dette.

Test uten å vente: kjør kommandoen fra cron-linja for hånd. Den skal lage `backup.log` med en OK-linje.
Tar en dump mer enn ca. 30 sekunder, bør intervallet økes (f.eks. `*/15`).

#### Pause backup

Fra systemsiden i `event-service-gui` (admin) kan backup pauses i 1 time, 24 timer eller til den slås på igjen
(langrenn-sprint/event-service-gui#245). Siden skriver `control/backup.json`, som er den eneste folderen GUI-et kan
skrive til på serveren. `backup.sh` hopper over backupen mens pausen gjelder (`SKIP backup paused by …` i
`backup.log`), og cron-linja står urørt. En utløpt pause regnes som av, og en ødelagt fil stopper aldri backup.
Format: issue #23.

Uten GUI, på serveren:

```Shell
# pause til den slås på igjen
printf '{"paused": true, "by": "%s", "at": "%s", "until": null}' "$USER" "$(date -Iseconds)" > control/backup.json
# slå på igjen
rm control/backup.json
```

Skal backup stoppes helt (f.eks. når serveren ikke er i bruk), fjern cron-linja: `crontab -l | grep -v 'scripts/backup.sh' | crontab -`.

Standard oppbevaring på VM-en: alle dumper i 48 timer, én per dag i 30 dager
(`BACKUP_KEEP_HOURS` / `BACKUP_KEEP_DAYS` i `.env`).

### 2. Kopi til Google Cloud Storage

Bruk en egen, privat bucket (ikke bucketen med bilder) og en egen service account som bare har tilgang dit.
GCS sin soft delete (standard 7 dager) beskytter mot at filer slettes ved et uhell eller fra en kompromittert VM.

```Shell
gcloud storage buckets create gs://<backup-bucket> --location=europe-north1 \
  --uniform-bucket-level-access --public-access-prevention
gcloud iam service-accounts create langrenn-backup
gcloud storage buckets add-iam-policy-binding gs://<backup-bucket> \
  --member=serviceAccount:langrenn-backup@<project>.iam.gserviceaccount.com \
  --role=roles/storage.objectAdmin   # kun på denne bucketen (rclone må liste og overskrive daglig fil)
gcloud iam service-accounts keys create backup-sa.json \
  --iam-account=langrenn-backup@<project>.iam.gserviceaccount.com
# slett filer i bucketen etter 30 dager
echo '{"rule":[{"action":{"type":"Delete"},"condition":{"age":30}}]}' > lifecycle.json
gcloud storage buckets update gs://<backup-bucket> --lifecycle-file=lifecycle.json
```

Kopier `backup-sa.json` til deploy-folderen på VM-en (`chmod 600 backup-sa.json`) og legg til i `.env`:

```Shell
BACKUP_GCS_BUCKET=<backup-bucket>
# valgfritt: BACKUP_GCS_PREFIX=mongo  BACKUP_GCS_CREDENTIALS=backup-sa.json
```

### 3. Kopi til lokal PC

På PC-en (krever ssh-tilgang til VM-en):

```Shell
crontab -e
*/5 * * * * BACKUP_SSH_KEY=$HOME/.ssh/key.pem /path/to/deploy/scripts/pull-backups.sh <user>@<domain/ip>:/home/<user>/deploy/backups >> $HOME/langrenn-sprint-backups/pull.log 2>&1
```

Filene havner i `~/langrenn-sprint-backups` (dumper i 7 dager, daglige beholdes).

Kjører løsningen som root på VM-en, er det `root@<domain/ip>:<sti til deploy>/backups` (f.eks. `/root/deploy/backups`): backup-filene kan bare leses av eieren.

### Restore

På en ny VM eller lokal PC: klon repoet, lag `.env` fra `.env.example` (se [Miljøvariable](#miljøvariable),
sett `INSTANCE_ROLE=standby`), og kjør:

```Shell
scripts/check-env.sh   # restore.sh kjører den også, og stopper ved feil
# hent en dump, f.eks. fra GCS: gcloud storage cp gs://<backup-bucket>/mongo/<fil> backups/
scripts/restore.sh backups/mongo_<YYYYmmdd_HHMMSS>.archive.gz
docker compose up -d
```

Collections i dumpen erstatter de som finnes i databasen. Brukere (admin-databasen) restores ikke,
så databasen bruker `DB_USER`/`DB_PASSWORD` fra `.env`.
Test restore på en lokal PC før hvert arrangement.

### Systemstatus for GUI

`scripts/status.sh` skriver `status/system.json` hver gang backup eller restore kjører:
instansnavn og rolle, siste backup (og feil), opplasting til GCS, hvilken backup instansen er
restoret fra, MongoDB-versjon, antall dokumenter per collection, ledig disk og minne, og status, image og
byggetidspunkt, minne- og CPU-bruk for hver tjeneste (fra `docker inspect` og `docker stats`).
Fila inneholder ingen personopplysninger eller hemmeligheter. Format: se issue #13.

- `status/` mountes read-only inn i `event-service-gui` (`SYSTEM_STATUS_FILE`).
- `INSTANCE_NAME` og `INSTANCE_ROLE` i `.env` sendes til GUI-et. Når rollen ikke er `production`,
  skal GUI-et vise et tydelig banner (langrenn-sprint/event-service-gui#198).
  **Sett `INSTANCE_ROLE=standby` på en reserveinstans** (f.eks. lokal PC etter restore).
- `restore.sh` lagrer hvilken fil som ble restoret i databasen `deploy_system`, collection `restores`.
- Oppdatere manuelt: `scripts/status.sh`

`backup.sh` oppdaterer fila hvert 5. minutt. For at systemsiden skal være ferskere (tjeneste nede,
container restartet), installer en systemd-timer som oppdaterer fila hvert 30. sekund:

```Shell
scripts/install-status-timer.sh          # hvert 30. sekund
scripts/install-status-timer.sh 15       # annet intervall
scripts/install-status-timer.sh --remove # fjerne
```

Skriptet ser selv hvem som kjører det:

- **root:** system-timer i `/etc/systemd/system`. Sjekk med `systemctl list-timers langrenn-status.timer`, logg med `journalctl -u langrenn-status.service`.
- **vanlig bruker** (i docker-gruppen): bruker-timer, og spør om sudo én gang for "linger" så den går etter utlogging og omstart. Sjekk med `systemctl --user list-timers langrenn-status.timer`, logg med `journalctl --user -u langrenn-status.service`.

### Anbefalt i tillegg

Slå på automatisk backup av serveren hos UpCloud. Det gir tilbake hele VM-en (`.env`, nginx, sertifikater),
mens dumpene over sikrer dataene.
