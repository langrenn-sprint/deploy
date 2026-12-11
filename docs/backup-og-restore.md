# Backup og restore

Tilbake til [README](../README.md).

Databasen tas backup av mens alt kjører (`mongodump`, uten nedetid), hvert 5. minutt. Hver backup er én
komprimert fil som kan restores på en ny server eller en lokal PC. **Filene inneholder personopplysninger
(GDPR):** aldri i git, og bucketen i skyen skal være privat.

| Skript | Kjøres på | Hva |
| --- | --- | --- |
| `backup.sh` | serveren (cron) | Dump til `backups/`, siste per dag i `backups/daily/`, rydder gamle filer, laster opp til GCS |
| `pull-backups.sh` | lokal PC (cron) | Henter `backups/` fra serveren med rsync over ssh |
| `restore.sh` | ny server / lokal PC | Restorer en dump inn i `mongodb` |

Tre kopier er målet: på serveren, i Google Cloud Storage og på en lokal PC. I tillegg automatisk backup av
hele serveren hos UpCloud, som gir tilbake `.env`, nginx og sertifikater (det dumpene ikke dekker).

## Backup på serveren

Som brukeren som kjører løsningen (ofte `root`), i deploy-folderen:

```Shell
mkdir -p backups
(crontab -l 2>/dev/null; echo "*/5 * * * * $(pwd)/scripts/backup.sh >> $(pwd)/backups/backup.log 2>&1") | crontab -
crontab -l             # linja skal ha den faktiske stien til deploy-folderen
```

Etter 5 minutter: `tail backups/backup.log`. Hver linje viser filstørrelse og hvor lang tid dumpen tok.
Tar en dump mer enn ca. 30 sekunder, øk intervallet (f.eks. `*/15`).

Oppbevaring på serveren: alle dumper i 48 timer, én per dag i 30 dager (`BACKUP_KEEP_HOURS` /
`BACKUP_KEEP_DAYS` i `.env`).

### Finnes ikke `backup.log`?

Fila lages av cron-linja (`>> …/backup.log`), ikke av skriptet. Mangler den, har jobben aldri kjørt:

1. `crontab -l` viser ikke linja: den er ikke lagt inn, eller lagt inn for en annen bruker
   (`sudo crontab -e` gir roots crontab).
2. Stien i linja finnes ikke (f.eks. `/home/root/...` i stedet for `/root/...`).
3. `backups/` mangler eller eies av en annen bruker. I `journalctl -u cron --since today` vises det som
   `(CRON) info (No MTA installed, discarding output)`.

Test uten å vente: kjør kommandoen fra cron-linja for hånd. Den skal lage `backup.log` med en OK-linje.

### Pause og stopp

Fra systemsiden i GUI-et (admin) kan backup pauses i 1 time, 24 timer eller til den slås på igjen. Siden
skriver `control/backup.json`, den eneste folderen GUI-et kan skrive til på serveren. `backup.sh` hopper over
backupen mens pausen gjelder (`SKIP backup paused by …` i loggen). En utløpt pause regnes som av, og en
ødelagt fil stopper aldri backup. Format: issue #23.

Uten GUI:

```Shell
printf '{"paused": true, "by": "%s", "at": "%s", "until": null}' "$USER" "$(date -Iseconds)" > control/backup.json   # pause
rm control/backup.json                                    # slå på igjen
crontab -l | grep -v 'scripts/backup.sh' | crontab -      # stopp helt (fjerner cron-linja)
```

## Kopi til Google Cloud Storage

Egen, privat bucket (ikke bucketen med bilder) og egen service account som bare har tilgang dit. GCS sin
soft delete (standard 7 dager) beskytter mot sletting ved et uhell eller fra en kompromittert server.

```Shell
gcloud storage buckets create gs://<backup-bucket> --project=<project> --location=europe-north1 \
  --uniform-bucket-level-access --public-access-prevention
gcloud iam service-accounts create langrenn-backup --project=<project>
gcloud storage buckets add-iam-policy-binding gs://<backup-bucket> \
  --member=serviceAccount:langrenn-backup@<project>.iam.gserviceaccount.com \
  --role=roles/storage.objectAdmin   # bare på denne bucketen (rclone må liste og overskrive daglig fil)
gcloud iam service-accounts keys create backup-sa.json \
  --iam-account=langrenn-backup@<project>.iam.gserviceaccount.com
echo '{"rule":[{"action":{"type":"Delete"},"condition":{"age":30}}]}' > lifecycle.json   # slett etter 30 dager
gcloud storage buckets update gs://<backup-bucket> --lifecycle-file=lifecycle.json
```

Kopier `backup-sa.json` til deploy-folderen på serveren (`chmod 600 backup-sa.json`) og legg til i `.env`:

```Shell
BACKUP_GCS_BUCKET=<backup-bucket>
# valgfritt: BACKUP_GCS_PREFIX=mongo  BACKUP_GCS_CREDENTIALS=backup-sa.json
```

Neste backup laster opp; `backup.log` viser `OK uploaded to gs://...`, og systemsiden viser opplastingen.

## Kopi til lokal PC

På PC-en (krever ssh-tilgang til serveren):

```Shell
crontab -e
*/5 * * * * BACKUP_SSH_KEY=$HOME/.ssh/key.pem /path/to/deploy/scripts/pull-backups.sh <user>@<server>:<sti til deploy>/backups >> $HOME/langrenn-sprint-backups/pull.log 2>&1
```

Filene havner i `~/langrenn-sprint-backups` (dumper i 7 dager, daglige beholdes). Kjører serveren som root:
`root@<server>:/root/deploy/backups`, siden backup-filene bare kan leses av eieren.

## Restore

På en ny server eller lokal PC: sett opp som i [installasjon.md](installasjon.md) steg 2–3, med
`INSTANCE_ROLE=standby` (reserve) og egne hemmeligheter. Så:

```Shell
scripts/check-env.sh      # restore.sh kjører den også, og stopper ved feil
# hent en dump, f.eks. fra GCS:
#   gcloud storage cp gs://<backup-bucket>/mongo/<fil> backups/
scripts/restore.sh backups/mongo_<YYYYmmdd_HHMMSS>.archive.gz
docker compose up -d
```

- Collections i dumpen erstatter de som finnes i databasen.
- Brukerne i databasen (admin) restores ikke: databasen bruker `DB_USER`/`DB_PASSWORD` fra `.env`.
- Filnavnet har serverens klokkeslett (UTC på UpCloud, med mindre tidssonen er endret).
- Systemsiden viser hvilken fil instansen er restoret fra.

**Test restore på en lokal PC før hvert arrangement.**
