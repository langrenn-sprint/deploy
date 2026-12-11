# Drift

Daglig drift av en instans som kjører. Tilbake til [README](../README.md).
Alt kjøres i deploy-folderen, som brukeren som kjører løsningen.

## Starte og stoppe

```Shell
docker compose up -d                  # start alt (det som er endret startes på nytt)
docker compose up -d event-service-gui   # én tjeneste og det den trenger (depends_on)
docker compose stop                   # stopp alt; containere og data beholdes
docker compose down                   # stopp og fjern containerne; data i data/db beholdes
```

Tjenestene har `restart: unless-stopped`: de starter igjen etter krasj og omstart av serveren
(ikke `mongo-express` i dev-profilen).

## Oppdatere tjenester

Tjenesten er nede noen sekunder under omstart, så unngå det midt i et løp. De andre fortsetter å kjøre.

**Nytt image fra CI** (etter merge til main publiseres `ghcr.io/langrenn-sprint/<tjeneste>:latest`):

```Shell
gh run list -R langrenn-sprint/event-service-gui --limit 1   # vent til bygget er ferdig
docker compose pull event-service-gui
docker compose up -d event-service-gui    # lager ny container bare hvis imaget er endret
docker image prune -f                     # slett gamle versjoner, se "Rydde" under
```

Alle på en gang: `docker compose pull && docker compose up -d && docker image prune -f`.

**Lokalt bygd image** (teste egen kode før merge). Bygg med samme navn som i `docker-compose.yml`:

```Shell
cd ~/src/langrenn-sprint/event-service-gui
docker build -t ghcr.io/langrenn-sprint/event-service-gui:latest .
cd ~/src/langrenn-sprint/deploy
docker compose up -d event-service-gui    # ikke pull: det overskriver det lokale imaget
```

Neste `docker compose pull` henter versjonen fra ghcr igjen.

**Sjekk etterpå:**

```Shell
docker compose ps event-service-gui       # "Up X seconds"
docker compose images event-service-gui   # image-ID og når det ble bygd
docker compose logs -f event-service-gui  # feil ved oppstart
scripts/status.sh                         # systemsiden viser nytt image med en gang
```

## Oppdatere deploy-repoet

```Shell
git pull
scripts/check-env.sh      # nye variable kan ha kommet til i .env.example
docker compose up -d      # tar i bruk endringer i docker-compose.yml
```

## Logger

```Shell
docker compose logs -f                        # alle tjenestene
docker compose logs --tail 100 race-service   # siste linjer fra én
```

### Feillogg

`event-service-gui` og `integration-service` skriver feil til `error.log` i deploy-folderen (bind-mount).
Fila må finnes før første `docker compose up` (`touch error.log`), ellers stopper compose med
`bind source path does not exist`. Den er ikke i git, fordi den kan inneholde personopplysninger
(navn, brukernavn).

Eldre instanser hadde `error.log` i git, og der stopper `git pull` på lokale endringer. Flytt den til side
mens du henter, så skriver tjenestene videre uten omstart:

```Shell
mv error.log error.log.keep && git checkout -- error.log && git pull && mv error.log.keep error.log
```

## Utviklingsmodus (lokal kode, hot reload)

`docker-compose.dev.yml` bygger tjenestene fra de lokale repoene ved siden av `deploy/` og monterer
kildekoden inn i containerne. Bare for utvikling, ikke på server.

```Shell
docker compose -f docker-compose.yml -f docker-compose.dev.yml up --build
```

Eller `COMPOSE_FILE=docker-compose.yml:docker-compose.dev.yml` i `.env`, så holder `docker compose up --build`.

- API-tjenestene og `event-service-gui` starter på nytt ved endringer i koden. Templates i GUI-et vises uten omstart.
- `integration-service` har ikke automatisk omstart: `docker compose restart integration-service`.
- Etter endringer i avhengigheter (`pyproject.toml`/`uv.lock`): kjør på nytt med `--build`.
- Dev-imagene heter `<tjeneste>:dev` og erstatter ikke `ghcr.io/...:latest`.

## Rydde

Alle tjenestene bruker `:latest`. Ved pull (eller lokal build) flyttes taggen til det nye imaget,
og det gamle blir liggende uten tag (`<none>` i `docker images`). Uten rydding fyller dette disken
over tid (se ledig disk på systemsiden).

```Shell
df -h /                    # hvor full er disken
docker system df           # hvor mye images tar, og hvor mye kan frigjøres (RECLAIMABLE)
docker image prune -f      # sletter images uten tag; images som er i bruk røres ikke
docker image prune -af     # sletter også alle images som ingen container bruker
```

Med `-a` forsvinner også images til tjenester som ikke kjører (f.eks. `mongo-express`); de hentes
igjen ved neste `pull`/`up`.

Ukentlig rydding med cron, i tilfelle noen glemmer det (søndag kl. 04):

```Shell
(crontab -l 2>/dev/null; echo "0 4 * * 0 docker image prune -f >/dev/null 2>&1") | crontab -
```

Unngå `docker system prune --volumes` på en server i bruk: den sletter også stoppede containere og volumer.
Databasen ligger i `data/db` (bind-mount) og berøres ikke, men det er lett å fjerne mer enn man tror.
