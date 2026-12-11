# HTTPS

GUI-et skal nås over https, med et domenenavn. To måter: **nginx + certbot** (brukt på produksjonsserveren)
eller **Caddy** (enklere, henter og fornyer sertifikat selv). Tilbake til [README](../README.md).

Uansett valg:

- **DNS:** et A-record som peker til serverens offentlige IP. Let's Encrypt utsteder ikke sertifikat for
  en ren IP-adresse. For en testserver virker et [sslip.io](https://sslip.io)-navn uten oppsett:
  `145-225-77-18.sslip.io` peker til `145.225.77.18`. Sjekk med `getent ahostsv4 <navn>`.
- **Brannmur** hos skyleverandøren (Docker åpner publiserte porter forbi `ufw`). Hos UpCloud: serveren →
  Firewall → Public Firewall. **Legg inn reglene før du slår den på**, ellers stenger «Drop all» også ssh.
  - Inn: Accept TCP 22, 80 og 443. Standardregel inn: Drop all. Ut: Accept all.
  - Ikke åpne GUI-porten (8080/8081), API-portene (8082 og oppover) eller 27017.
  - Slå på mens ssh-økta er åpen, og sjekk at en ny ssh-innlogging virker.
- **`SESSION_COOKIE_SECURE=true`** i `.env`, så sesjons-cookien bare sendes over https. Deretter
  `docker compose up -d event-service-gui`. Se [miljovariabler.md](miljovariabler.md#session_cookie_secure).

## nginx + certbot

1. Installer nginx og certbot, og lag sertifikat for domenet.
2. nginx-config:
   - port 80: videresend til https (`return 301 https://$host$request_uri;`)
   - port 443: `proxy_pass` til GUI-et på `http://127.0.0.1:8081`
   - port 8080 (den gamle adressen til GUI-et): videresend til https på 443 med samme sti, så gamle lenker
     virker. Ikke send den rett til GUI-et: over http sender ikke nettleseren sesjons-cookien når
     `SESSION_COOKIE_SECURE=true`, og innlogging virker ikke. Behold `listen`-linja og bytt `proxy_pass` med:
     ```nginx
     return 301 https://$host$request_uri;
     ```
3. `sudo nginx -t && sudo systemctl reload nginx`. Se hele configen med `sudo nginx -T`
   (filene i `sites-enabled/` er symlinker).
4. `GUI_PORT=8081` i `.env`, så GUI-et ikke krasjer med nginx på 8080 («failed to bind host port
   0.0.0.0:8080/tcp: address already in use»). Hold 8081 stengt i brannmuren: GUI-et nås bare via nginx.
5. `SESSION_COOKIE_SECURE=true` i `.env`, og `docker compose up -d event-service-gui`.

## Caddy

1. Installer og konfigurer:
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
   Advarselen «no OCSP stapling» er ufarlig. Caddy slår på HTTP/3 (UDP 443); uten brannmurregel for UDP 443
   bruker nettleseren vanlig https over TCP.
2. `SESSION_COOKIE_SECURE=true` i `.env`, og `docker compose up -d event-service-gui`.

Bytte fra sslip.io til eget domene: pek domenet til serverens IP, bytt navnet i `Caddyfile` og kjør
`sudo systemctl reload caddy`. Caddy henter nytt sertifikat selv.

## Sjekk

- `https://<navn>` viser GUI-et, og innlogging virker.
- `curl -I http://<navn>` sender videre til `https://`.
- `http://<server-ip>:8080` (eller 8081) svarer ikke utenfra.

Havner du på innloggingssiden igjen etter innlogging, har GUI-et ikke fått med seg innstillingen:
`docker compose exec event-service-gui env | grep SESSION_COOKIE_SECURE`.
