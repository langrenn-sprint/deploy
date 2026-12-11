# Systemstatus

Systemsiden i `event-service-gui` (`/system`, bare admin) viser tilstanden til instansen. Tilbake til [README](../README.md).

## Hva den viser

- **Instans:** navn og rolle (`INSTANCE_NAME`, `INSTANCE_ROLE`). Er rollen ikke `production`, vises et tydelig
  banner på alle sider. Sett `INSTANCE_ROLE=standby` på en reserveinstans.
- **Backup:** siste vellykkede backup, siste feil, opplasting til GCS, og om backup er pauset (med knapp for
  pause / slå på igjen).
- **Restore:** hvilken backup-fil instansen er restoret fra, og når.
- **Database:** MongoDB-versjon og antall dokumenter per collection.
- **Maskin:** ledig disk og minne.
- **Tjenester:** status, image og byggetidspunkt, minne- og CPU-bruk for hver tjeneste.

Siden oppdaterer seg selv. Ingen personopplysninger eller hemmeligheter vises.

## Hvordan det virker

`scripts/status.sh` på verten samler informasjonen (fra MongoDB, `docker inspect`, `docker stats`,
`/proc/meminfo`) og skriver `status/system.json`. Mappa `status/` mountes read-only inn i GUI-et
(`SYSTEM_STATUS_FILE`). Format: issue #13.

Fila skrives av:
- en systemd-timer hvert 30. sekund (se under)
- `backup.sh` etter hver backup, og `restore.sh` etter restore
- for hånd: `scripts/status.sh`

`restore.sh` lagrer også hvilken fil som ble restoret i databasen (`deploy_system.restores`), så historikken
følger dataene.

## Timeren

```Shell
scripts/install-status-timer.sh          # hvert 30. sekund
scripts/install-status-timer.sh 15       # annet intervall
scripts/install-status-timer.sh --remove # fjerne
```

Skriptet ser selv hvem som kjører det:

- **root:** system-timer i `/etc/systemd/system`. Sjekk: `systemctl list-timers langrenn-status.timer`,
  logg: `journalctl -u langrenn-status.service`.
- **vanlig bruker:** bruker-timer, og spør om sudo én gang for «linger», så den går etter utlogging og
  omstart. Sjekk og logg med `--user`: `systemctl --user list-timers langrenn-status.timer`,
  `journalctl --user -u langrenn-status.service`.

Viser siden at statusen er utdatert (rød tid for «generert»), kjører ikke timeren: sjekk den som over.
