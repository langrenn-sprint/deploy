# deploy

Kjøremiljø for langrenn-sprint: én `docker compose`-fil som starter alle tjenestene (GUI, API-er og
MongoDB), pluss skript for backup, restore og systemstatus. Kjøres på en VM i skyen (UpCloud) og,
som reserve, på en lokal PC.

## Dokumentasjon

| Hva du skal gjøre | Les |
| --- | --- |
| Sette opp en ny server eller reserve-PC | [docs/installasjon.md](docs/installasjon.md) |
| HTTPS med nginx og certbot i containere, brannmur | [docs/https.md](docs/https.md) |
| Fylle ut og forstå `.env` | [docs/miljovariabler.md](docs/miljovariabler.md) og [`.env.example`](.env.example) |
| Oppdatere tjenester, logger, feilsøking, utviklingsmodus | [docs/drift.md](docs/drift.md) |
| Backup, pause backup, kopi til sky/PC, restore | [docs/backup-og-restore.md](docs/backup-og-restore.md) |
| Systemsiden i GUI-et og hva den viser | [docs/systemstatus.md](docs/systemstatus.md) |

## Tjenester

| Tjeneste | Port på verten | |
| --- | --- | --- |
| `event-service-gui` | 8080 (`GUI_PORT`, 8081 med https) | Brukergrensesnittet: arrangement, tidtaking, resultater, live, bilder |
| `event-service` | 8082 | API |
| `user-service` | 8086 | API: innlogging |
| `race-service` | 8088 | API |
| `photo-service` | 8092 | API |
| `competition-format-service` | 8094 | API |
| `mongodb` | 27017 (bare fra verten selv) | Database, data i `data/db` |
| `integration-service` | – | Valgfri: bilder til Google Cloud Storage (`COMPOSE_PROFILES=integration`) |
| `nginx`, `certbot` | 80, 443 (og 8080) | Valgfri: https foran GUI-et med Let's Encrypt-sertifikat (`COMPOSE_PROFILES=https`) |

Bare GUI-et skal nås utenfra. I produksjon er bare 22, 80 og 443 åpne i brannmuren (se [docs/https.md](docs/https.md)).

## Det du trenger oftest

Alt kjøres i deploy-folderen, som brukeren som kjører løsningen (på UpCloud ofte `root`).

```Shell
docker compose ps                         # hva kjører?
docker compose logs -f event-service-gui  # følg loggen til en tjeneste
docker compose pull && docker compose up -d   # hent nyeste images og start det som er endret
docker compose up -d event-service-gui    # start én tjeneste på nytt etter endring i .env
docker compose stop                       # stopp alt (data beholdes)
scripts/check-env.sh                      # sjekk .env (viser bare navn, aldri verdier)
scripts/status.sh                         # oppdater systemsiden nå
tail backups/backup.log                   # kjører backup?
```

Unngå omstart av tjenester midt i et løp: de er nede noen sekunder.

Ikke kjør `source .env` i skallet. `docker compose` leser `.env` selv, og variable som er eksportert i
skallet **overstyrer** `.env`, så endringer i fila ser ikke ut til å virke. Har du gjort det: logg ut og inn.

## Hemmeligheter og personopplysninger

Ikke i git (`.gitignore`): `.env`, nøkkelfilene `application_default_credentials.json` og `backup-sa.json`,
`error.log`, `backups/`, `data/`. Backupene og feilloggen inneholder personopplysninger (GDPR). Se [docs/miljovariabler.md](docs/miljovariabler.md).
