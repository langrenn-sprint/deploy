# HTTPS

GUI-et skal nås over https, med et domenenavn. nginx og certbot kjører som containere i `docker-compose.yml`
(profilen `https`): nginx tar imot på 80/443 og sender videre til GUI-et, certbot henter og fornyer
sertifikatet fra Let's Encrypt. All config ligger i repoet (`nginx/templates/`), ingenting installeres
på serveren. Tilbake til [README](../README.md).

## Før du starter

- **DNS:** et A-record som peker til serverens offentlige IP. Let's Encrypt utsteder ikke sertifikat for
  en ren IP-adresse. For en testserver virker et [sslip.io](https://sslip.io)-navn uten oppsett:
  `145-225-77-18.sslip.io` peker til `145.225.77.18`. Sjekk med `getent ahostsv4 <navn>`.
- **Brannmur** hos skyleverandøren (Docker åpner publiserte porter forbi `ufw`). Hos UpCloud: serveren →
  Firewall → Public Firewall. **Legg inn reglene før du slår den på**, ellers stenger «Drop all» også ssh.
  - Inn: Accept TCP 22, 80 og 443. Standardregel inn: Drop all. Ut: Accept all.
  - Port 80 må være åpen: Let's Encrypt sjekker domenet der, også ved hver fornyelse.
  - Ikke åpne GUI-porten (8081), API-portene (8082 og oppover) eller 27017. 8080 (GUI-ets gamle adresse)
    sender videre til https; åpne den bare hvis gamle lenker med `:8080` skal virke.
  - Slå på mens ssh-økta er åpen, og sjekk at en ny ssh-innlogging virker.

## Oppsett

I `.env` (se [miljovariabler.md](miljovariabler.md#public_hostname-certbot_email)):

```Shell
PUBLIC_HOSTNAME=sprint.example.no
CERTBOT_EMAIL=                      # valgfritt: varsel fra Let's Encrypt hvis fornyelsen svikter
COMPOSE_PROFILES=integration,https  # legg til https i lista du har
GUI_PORT=8081                       # nginx bruker 8080 til videresending
SESSION_COOKIE_SECURE=true          # sesjons-cookien sendes bare over https
```

Så, i deploy-folderen:

```Shell
scripts/check-env.sh                # advarer om at sertifikatet mangler: det er riktig her
scripts/init-https.sh               # første sertifikat, se under
docker compose up -d                # resten (GUI-et med GUI_PORT og SESSION_COOKIE_SECURE)
```

`init-https.sh` starter nginx med et midlertidig selvsignert sertifikat (nginx starter ikke uten), henter
et ekte sertifikat med certbot via port 80, laster nginx på nytt og starter `certbot`-tjenesten. Feiler
det (DNS, brannmur), står det i feilmeldingen; rett opp og kjør skriptet igjen. Prøv gjerne først med
`scripts/init-https.sh --staging`: testsertifikat uten Let's Encrypts grenser (5 like sertifikater per
uke), men ikke godkjent av nettlesere. Kjør så `scripts/init-https.sh --force` for et ekte.

Sertifikatene ligger i `certbot/` i deploy-folderen (ikke i git; dekkes av UpCloud-backupen av serveren).

### Fornyelse

Går av seg selv: `certbot`-tjenesten sjekker to ganger i døgnet og fornyer når det er under 30 dager
igjen, og nginx laster sertifikatet på nytt hver 6. time. Sjekk:

```Shell
docker compose run --rm --entrypoint certbot certbot certificates   # utløpsdato
docker compose run --rm --entrypoint certbot certbot renew --dry-run --webroot -w /var/www/certbot
```

### Endre nginx-configen

Rediger `nginx/templates/default.conf.template` (`${PUBLIC_HOSTNAME}` fylles inn ved oppstart), så
`docker compose up -d --force-recreate nginx` og `docker compose logs nginx`. Feil i configen gjør at nginx
ikke starter: test først med `docker compose exec nginx nginx -t` etter oppstart.

## Bytte fra nginx installert på serveren

For en server som har nginx og certbot installert direkte (slik produksjonsserveren ble satt opp). Tar et
par minutter, og GUI-et er utilgjengelig mens sertifikatet hentes (under ett minutt). Gjør det utenom løp.

```Shell
git pull                                       # deploy-folderen, med denne versjonen
# .env: PUBLIC_HOSTNAME, CERTBOT_EMAIL og https i COMPOSE_PROFILES som over
#       (GUI_PORT=8081 og SESSION_COOKIE_SECURE=true er allerede satt)
scripts/check-env.sh
sudo nginx -T | grep -E 'client_max_body_size|proxy_read_timeout'   # egne innstillinger? Se under
sudo systemctl disable --now nginx certbot.timer   # frigjør 80/443/8080, stopper gammel fornyelse
scripts/init-https.sh
docker compose up -d
```

Hadde den gamle configen egne innstillinger (f.eks. større `client_max_body_size` enn 50m), legg dem inn i
`nginx/templates/default.conf.template` før byttet.

**Tilbake til den gamle** hvis noe ikke virker:

```Shell
docker compose stop nginx certbot
sudo systemctl enable --now nginx certbot.timer
```

Når alt har virket en stund: `sudo apt remove nginx certbot` (det gamle sertifikatet i `/etc/letsencrypt`
kan slettes).

## Sjekk

- `https://<navn>` viser GUI-et, og innlogging virker.
- `curl -I http://<navn>` sender videre til `https://`.
- `http://<server-ip>:8081` svarer ikke utenfra.

Havner du på innloggingssiden igjen etter innlogging, har GUI-et ikke fått med seg innstillingen:
`docker compose exec event-service-gui env | grep SESSION_COOKIE_SECURE`.

`502 Bad Gateway`: nginx kjører, men GUI-et ikke: `docker compose ps event-service-gui`.
