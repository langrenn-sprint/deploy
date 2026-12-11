# Backup og restore

Tilbake til [README](../README.md).

Databasen tas backup av mens alt kjører (`mongodump`, uten nedetid), hvert 5. minutt. Hver backup er én
komprimert fil som kan restores på en ny server eller en lokal PC. **Filene inneholder personopplysninger
(GDPR):** aldri i git, og bucketen i skyen skal være privat.

| Skript | Kjøres på | Hva |
| --- | --- | --- |
| `backup.sh` | serveren (cron) | Dump til `backups/`, siste per dag i `backups/daily/`, rydder gamle filer, laster opp til GCS |
| `pull-backups.sh` | lokal PC (cron, valgfritt) | Henter `backups/` fra serveren med rsync over ssh, se [under](#valgfritt-kopi-på-lokal-pc) |
| `fetch-backup.sh` | ny server / lokal PC | Henter en backup fra Google Cloud Storage (uten `gcloud`) |
| `restore.sh` | ny server / lokal PC | Restorer en dump inn i `mongodb` |

Backupene ligger på serveren og kopieres automatisk til Google Cloud Storage, så de overlever at serveren
forsvinner. I tillegg tar UpCloud automatisk backup av hele serveren, som gir tilbake `.env`, nginx og
sertifikater (det dumpene ikke dekker). En kopi på lokal PC er [valgfri](#valgfritt-kopi-på-lokal-pc).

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

| | |
| --- | --- |
| Prosjekt | `sigma-celerity-257719` (samme som bildene) |
| Bucket | `gs://langrenn-sprint-backup`, `europe-north1`, privat (offentlig tilgang blokkert) |
| Service account | `langrenn-backup@sigma-celerity-257719.iam.gserviceaccount.com`, `objectAdmin` bare på denne bucketen |
| Oppbevaring | slettes etter 30 dager (lifecycle), pluss 7 dager soft delete mot sletting ved et uhell |

`backup.sh` laster opp hver nye dump (og daglig kopi) til `mongo/` i bucketen. Slå det på med nøkkelen og to
linjer i `.env`:

```Shell
# backup-sa.json: nøkkelen til service accounten (fra passordhvelvet), i deploy-folderen
chmod 600 backup-sa.json
echo "BACKUP_GCS_BUCKET=langrenn-sprint-backup" >> .env
# valgfritt: BACKUP_GCS_PREFIX=mongo  BACKUP_GCS_CREDENTIALS=backup-sa.json (standardverdiene)
```

Neste backup laster opp: `backup.log` viser `OK uploaded to gs://langrenn-sprint-backup/mongo`, og systemsiden
viser opplastingen. `scripts/fetch-backup.sh --list` viser hva som ligger i bucketen.

**Nøkkelen er en hemmelighet:** den gir lese- og slettetilgang til backupene, som har personopplysninger. Bare
i deploy-folderen (ikke i git, `.gitignore` dekker den) og i passordhvelvet. Er den kommet på avveie: slett den
og lag en ny (`gcloud iam service-accounts keys list/delete/create --iam-account=langrenn-backup@...`).

<details>
<summary>Slik ble bucketen og service accounten laget (for en ny bucket eller et nytt prosjekt)</summary>

```Shell
P=sigma-celerity-257719 B=langrenn-sprint-backup C=langrenn-sprint   # C: gcloud-konfigurasjon med riktig konto
gcloud storage buckets create gs://$B --project=$P --configuration=$C --location=europe-north1 \
  --uniform-bucket-level-access --public-access-prevention
echo '{"rule":[{"action":{"type":"Delete"},"condition":{"age":30}}]}' > lifecycle.json
gcloud storage buckets update gs://$B --lifecycle-file=lifecycle.json --configuration=$C
gcloud iam service-accounts create langrenn-backup --project=$P --configuration=$C
gcloud storage buckets add-iam-policy-binding gs://$B --configuration=$C \
  --member=serviceAccount:langrenn-backup@$P.iam.gserviceaccount.com \
  --role=roles/storage.objectAdmin   # bare på denne bucketen (rclone må liste og overskrive daglig fil)
(umask 077; gcloud iam service-accounts keys create backup-sa.json --configuration=$C \
  --iam-account=langrenn-backup@$P.iam.gserviceaccount.com)
```

`gcloud` med flere kontoer (jobb og privat): bruk en egen konfigurasjon og `--configuration`, så havner ingenting
i feil prosjekt: `gcloud config configurations create langrenn-sprint && gcloud auth login`.
</details>

## Restore

På en ny server eller lokal PC: sett opp som i [installasjon.md](installasjon.md) steg 2–3, med
`INSTANCE_ROLE=standby` (reserve) og egne hemmeligheter. Alle variable må være satt: `restore.sh` kjører
`check-env.sh` først og stopper ved feil. Så, fra deploy-folderen på maskinen du restorer til:

```Shell
cd ~/deploy                                       # deploy-folderen (/root/deploy på en server som kjører som root)
# 1. hent en backup
scripts/fetch-backup.sh --list                    # fra GCS: krever backup-sa.json og BACKUP_GCS_BUCKET i .env
f=$(scripts/fetch-backup.sh | tail -n1)           # siste backup til backups/ (eller gi et filnavn fra lista)
#    eller bruk en fil fra serveren (backups/), eller fra ~/langrenn-sprint-backups hvis PC-en henter kopier
# 2. restore og start
scripts/restore.sh "$f"
docker compose up -d
```

- Collections i dumpen erstatter de som finnes i databasen.
- Brukerne i databasen (admin) restores ikke: databasen bruker `DB_USER`/`DB_PASSWORD` fra `.env`.
- Filnavnet har serverens klokkeslett (UTC på UpCloud, med mindre tidssonen er endret).
- Systemsiden viser hvilken fil instansen er restoret fra.

**Test restore på en lokal PC før hvert arrangement**, gjerne helt fra GCS som over: da er både
backupen, opplastingen og nøkkelen sjekket.

## Valgfritt: kopi på lokal PC

**Trengs normalt ikke.** Google Cloud Storage dekker kopien utenfor serveren. Denne kopien er en reserve hvis
du også vil være uavhengig av Google: f.eks. hvis Google-kontoen eller nøkkelen (`backup-sa.json`) er
utilgjengelig, eller hvis det ikke er nett til skyen der reserve-PC-en står.

Ulemper å veie mot:

- Personopplysninger lagres på PC-ens disk (GDPR): bruk en PC med kryptert disk, og ikke en delt maskin.
- Cron-jobben trenger en ssh-nøkkel som kan logge inn på serveren (som root, siden backupene eies av root).
- PC-en henter bare når den er på. Kjøringer som faller bort hentes inn ved neste kjøring.

Slik virker det: en cron-jobb **på PC-en** kjører `scripts/pull-backups.sh`, som logger inn på serveren med
ssh og henter nye filer fra `backups/` med rsync. Filene havner i `~/langrenn-sprint-backups`. Dumper
beholdes i 7 dager (`PULL_KEEP_DAYS`), daglige beholdes alltid. Én gang i døgnet holder:

```Shell
crontab -e
0 7 * * * BACKUP_SSH_KEY=$HOME/.ssh/key.pem /path/to/deploy/scripts/pull-backups.sh root@<server>:/root/deploy/backups >> $HOME/langrenn-sprint-backups/pull.log 2>&1
```

Kjører serveren som egen bruker: `<user>@<server>:/home/<user>/deploy/backups`. Slå av igjen ved å fjerne
linjen med `crontab -e`.
