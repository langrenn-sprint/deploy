# Miljøvariable (`.env`)

Tilbake til [README](../README.md). Mal med alle variable og korte forklaringer: [`.env.example`](../.env.example).

```Shell
cp .env.example .env && chmod 600 .env   # fyll inn, se installasjon.md
scripts/check-env.sh                     # sjekk: skal ende med en OK-linje
```

Etter en endring i `.env`: start de berørte tjenestene på nytt med `docker compose up -d <tjeneste>`
(eller `docker compose up -d` for alle). Ikke `source .env` i skallet: eksporterte variable overstyrer `.env`.

## Hemmeligheter

`.env` er ikke i git og tas ikke med i backupene: den inneholder alle hemmelighetene. En ny instans eller
reserveinstans skal ikke ha en kopi av `.env` fra produksjon:

- `JWT_SECRET`, `FERNET_KEY`: lag nye (alle må logge inn på nytt, det skjer uansett ved bytte av instans).
- `DB_USER`, `DB_PASSWORD`: lag nye. Brukerne i databasen restores ikke (se [backup-og-restore.md](backup-og-restore.md#restore)).
- `ADMIN_PASSWORD` og `application_default_credentials.json`: fra passordhvelvet / GCP, ikke fra backup.

## `check-env.sh`

Sjekker at alle variable som `docker-compose.yml` trenger er satt, at hemmeligheter ikke er plassholdere
eller eksempelverdier, at `FERNET_KEY` er gyldig, at filer og mapper som mountes finnes, og at `.env` bare
kan leses av eieren. Den viser bare navn, aldri verdier. `restore.sh` kjører den først og stopper ved feil.

`docker compose up` stopper også selv på det verste:
- påkrevde variable står som `${VAR:?}` i `docker-compose.yml`. Mangler en eller er tom:
  `required variable VAR is missing a value` (bare den første; `check-env.sh` viser alle).
- bind-mounts har `create_host_path: false`. Mangler filen eller mappen: `bind source path does not exist`
  i stedet for at Docker lager en tom mappe.

### Når du endrer `docker-compose.yml`

- Ny variabel: legg den også i `.env.example`.
- Påkrevd variabel: `${VAR:?}`. Valgfri: `${VAR:-}` (tom) eller `${VAR:-verdi}` (standardverdi), da sjekker
  verken compose eller `check-env.sh` den. Står den med `:?` ett sted, er den påkrevd overalt.
- Ny bind-mount: `create_host_path: false`. Mapper legges også i `DIR_MOUNTS` i `check-env.sh`.
- Compose sjekker alle tjenester, også når du bare starter noen. Vil du ikke endre fila, sett en
  uviktig verdi i `.env`, f.eks. `GOOGLE_STORAGE_SERVER=unused`.

## Variable som trenger forklaring

### `FERNET_KEY`

Krypterer sesjons-cookien i GUI-et. Egen nøkkel for hver instans, og del den aldri (ikke i git, ikke i
dokumentasjon). En nøkkel som har stått i koden eller i en README er offentlig: da kan hvem som helst lage en
gyldig innloggings-cookie. Ny nøkkel logger ut alle én gang, så bytt utenom løp:

```Shell
python3 -c 'import base64, os; print(base64.urlsafe_b64encode(os.urandom(32)).decode())'   # ny nøkkel
vim .env                                  # FERNET_KEY=<ny nøkkel>
scripts/check-env.sh                      # sjekk at den er gyldig; ugyldig nøkkel = GUI-et starter ikke
docker compose up -d event-service-gui
```

### `JWT_EXP_DELTA_SECONDS`

Hvor lenge et token gjelder. GUI-et fornyer tokenet når halve levetiden har gått, så en aktiv bruker holdes
innlogget. En innlogging uten aktivitet utløper etter denne tiden. 3600 (1 time) er passe.
Etter endring: `docker compose up -d user-service` (gjelder nye token).

### `JWT_MAX_SESSION_SECONDS`

Maks lengde på en innlogging, regnet fra innlogging med passord. Etter dette avviser user-service fornyelse,
og brukeren må logge inn på nytt. GUI-et bruker samme verdi som levetid (`max_age`) på sesjons-cookien, så
innloggingen overlever at nettleseren lukkes. Standard 86400 (24 t).
Etter endring: `docker compose up -d user-service event-service-gui`.

### `SESSION_COOKIE_SECURE`

Gjør at nettleseren bare sender sesjons-cookien over https. `true` der GUI-et nås via https (se
[https.md](https.md)). `false` (standard) der det brukes over vanlig http, f.eks. en reserve-PC på lokalt nett:
med `true` der lagrer ikke nettleseren cookien, og innlogging virker ikke (ingen feilmelding, man havner bare
på innloggingssiden igjen). Etter endring: `docker compose up -d event-service-gui`.

### `GUI_PORT`

Porten GUI-et publiseres på, standard 8080. Med https-profilen: 8081, så nginx kan bruke 8080 til
videresending (se [https.md](https.md)). Bare et portnummer.

### `PUBLIC_HOSTNAME`, `CERTBOT_EMAIL`

Brukes av https-profilen (nginx + certbot, se [https.md](https.md)). `PUBLIC_HOSTNAME` er domenenavnet GUI-et
nås på, f.eks. `sprint.example.no`, uten `https://`. `CERTBOT_EMAIL` er valgfri: Let's Encrypt sender varsel
dit hvis sertifikatet holder på å gå ut.

### `COMPOSE_PROFILES`

Kommaseparert liste med valgfrie deler, f.eks. `integration,https`:

- `integration` starter integration-service (bilder til Google Cloud Storage), og krever da `files/`
  (`LOCAL_PHOTO_DIRECTORY`) og `application_default_credentials.json`.
- `https` starter nginx og certbot foran GUI-et, se [https.md](https.md).

Tom: bare kjernetjenestene.

### `INSTANCE_NAME`, `INSTANCE_ROLE`

Vises i GUI-et. `INSTANCE_ROLE` er `production`, `standby` eller `test`; alt annet enn `production` gir et
tydelig banner på alle sider. Se [systemstatus.md](systemstatus.md).

### `BACKUP_*`

Valgfrie innstillinger for `backup.sh`: se [backup-og-restore.md](backup-og-restore.md).
