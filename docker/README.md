# Docker-Betrieb

Für das Deployment auf AlmaLinux mit dem bereits installierten **Host-Nginx**
gilt die ausführliche [Deployment- und Nginx-Anleitung](DEPLOYMENT-NGINX.md).
In dieser Variante nur `docker compose up -d postgres shiny-app` verwenden;
der zusätzliche Compose-Nginx würde mit dem vorhandenen Proxy kollidieren.

Das Produktionsimage enthält die aktuelle App unter `shiny/` und startet sie
direkt mit `shiny::runApp()`. Ein zusätzlicher Shiny Server ist nicht erforderlich.
Der Prozess läuft mit UID/GID `10001:10001`; App-Dateien und Paketbibliothek
sind nur lesbar. Ausgaben gehen an die Containerlogs.

## Bauen und starten

Aus der Projektwurzel:

```bash
docker build -t klimahistorie:local .
docker run --rm --name klimahistorie-local \
  -p 127.0.0.1:3838:3838 klimahistorie:local
```

Die App ist unter http://127.0.0.1:3838 erreichbar. Die Bindung an localhost
ist für lokale Tests gedacht, nicht als öffentliche Freigabe.

Ein anderer Port im Container wird über `SHINY_PORT` eingestellt:

```bash
docker run --rm -e SHINY_PORT=8080 \
  -p 127.0.0.1:3838:8080 klimahistorie:local
```

Erlaubt sind ganze Portnummern von 1024 bis 65535. Standard ist 3838.

Der Shiny-Prototyp selbst benötigt keine persistenten Volumes; PostgreSQL in
Compose verwendet dagegen das dauerhafte Volume `postgres_data`. Optional kann Shiny
mit schreibgeschütztem Root-Dateisystem und einem temporären R-Verzeichnis laufen:

```bash
docker run --rm --read-only \
  --tmpfs /tmp:rw,nosuid,nodev,size=256m,mode=1777 \
  --cap-drop ALL --security-opt no-new-privileges:true \
  -p 127.0.0.1:3838:3838 klimahistorie:local
```

Der Healthcheck ruft alle 30 Sekunden die lokale HTTP-Startseite ab und prüft
auf den App-Namen; HTTP-Fehler führen zum Fehlschlag.
Er prüft nicht sämtliche reaktiven Funktionen oder
WebSocket-Verbindungen. Status und Logs lassen sich wie folgt anzeigen:

```bash
docker inspect --format '{{.State.Health.Status}}' klimahistorie-local
docker logs klimahistorie-local
```

## Abhängigkeiten und Wartung

Die R-4.5.3-Basis ist auf einen Multiarch-Digest festgelegt. Builder und Runtime
verwenden dasselbe Basisimage. Zusätzliche Buildbibliotheken werden nur im
Builder installiert; die Runtime erhält libuv, libpq, CA-Zertifikate sowie die
für Leaflet-Abhängigkeiten benötigten Geodaten-, SSL- und PNG-Bibliotheken.
Die Rocker-R-Basis selbst enthält bereits einige System-/Buildwerkzeuge;
dies ist kein distroless Image.

`docker/renv.lock` enthält `shiny`, `bslib`, `htmltools`, `renv`, `DBI`, `RPostgres`,
`pool`, `ggplot2`, `plotly`, `lubridate`, `leaflet`, `shinycssloaders` und deren
Laufzeitabhängigkeiten. Die Versionen
stammen aus dem projektweiten Lockfile. `renv` wird beim Build in Version 1.2.4
installiert; beim Start werden keine Pakete heruntergeladen.
Der renv-Cache ist beim Build deaktiviert, damit die kopierte Bibliothek keine
Symlinks auf einen außerhalb des Images liegenden Cache enthält.
Der Sass-Dateicache liegt beim Start unter `file.path(tempdir(), "sass-cache")`.
Damit bleibt das Home-Verzeichnis schreibgeschützt, während identische
Theme-Kompilierungen ihre Ergebnisse im R-Prozess wiederverwenden. `/tmp` muss
für R beschreibbar sein. Den Sass-Cache nicht deaktivieren: Wiederholte
Startseitenaufrufe (auch durch den Healthcheck) können sonst jeweils neue
`bslib-*`-Verzeichnisse erzeugen und die Container-Schicht stark vergrößern.
Cachedateien nicht während laufender Shiny-Sitzungen löschen.

Nach einem Image-Build prüft der isolierte Regressionstest wiederholte HTTP-GETs:

```bash
bash docker/tests/test-sass-cache.sh klimahistorie:local
```

Der Test veröffentlicht keine Ports, verwendet keine Datenbank oder Secrets und
entfernt seinen eigenen Testcontainer beim Beenden. Nach Aufwärmen müssen die
Anzahl der bslib-Verzeichnisse und der Cachedateien bei 30 identischen
Startseitenaufrufen konstant bleiben. Das ersetzt keinen Browser-/Interaktionstest
oder die Beobachtung des Dateiwachstums im produktiven Betrieb.

Lokaler Vergleich am 10.12.2026 mit Shiny 1.14.0, bslib 0.12.0 und Sass 0.4.10:
Das bisherige Image ohne Cache wuchs während 30 GETs von 6 auf 51
bslib-Verzeichnisse. Das Testimage mit korrigiertem Startskript blieb nach dem
Aufwärmen bei 2 Verzeichnissen und 7 Cachedateien (387942 Bytes), vor und nach
30 GETs. Die genaue Anzahl neuer Verzeichnisse pro GET ist damit nicht auf eins
festgelegt; der Vergleich bestätigt das Wachstum ohne Cache und die Wiederverwendung
mit Cache. Beide Tests liefen ohne Datenbankzugang in separaten Containern.
Browserinteraktionen und der VPS-Betrieb sind damit noch nicht geprüft.

Nach bewusstem Aktualisieren des Projekt-Lockfiles aus der Projektwurzel in R:

```r
source("docker/update-lock.R")
```

Bei neuen direkten App-Abhängigkeiten die Startliste in diesem Skript ergänzen.
Bei einem R-/renv-Upgrade außerdem Basisimage/Digest und die Bootstrap-Version
in `docker/restore.R` anpassen. Danach das Image neu bauen und testen.
Das Skript verändert weder das Projekt-Lockfile noch die lokale Paketbibliothek.

R-Paketversionen und Basisimage sind festgelegt; Ubuntu-Sicherheitsupdates aus
APT und die Verfügbarkeit historischer R-Pakete bleiben externe Abhängigkeiten.
Builds sind daher nicht vollständig bitweise reproduzierbar.
Die Lockdatei übernimmt Paketversionen, enthält jedoch keine Prüfsummen der
Quellarchive; auch der renv-Bootstrap setzt Vertrauen in das HTTPS-Repository voraus.
Der Build benötigt
Netzwerkzugriff auf Docker Hub, Ubuntu-Paketquellen und das im Lockfile
konfigurierte R-Repository. APT-Fehler brechen den Build ab.

Die `.dockerignore` verwendet eine Allowlist. Nur erforderliche Startskripte,
Lockfile, R-App-Code und aktive CSS-/JS-/PNG-/JPG-Assets gelangen in den Build-Kontext.
Neue Assettypen müssen dort ausdrücklich ergänzt werden. Tests, alte App,
archivierte Styles, ETL, lokale Konfigurationen und Secrets sind ausgeschlossen.

## Compose und Produktion

`docker-compose.yml` enthält Shiny, PostgreSQL 17 und Nginx. PostgreSQL ist im
`database_network` intern auf Port 5432 erreichbar; für hostseitige Imports wird
zusätzlich ausschließlich `127.0.0.1:5433` veröffentlicht. Eine bestehende
PostgreSQL-Installation auf Host-Port 5432 bleibt damit unverändert.
Shiny verbindet dieses Netz mit dem Proxy-Netz; Nginx selbst hat keinen Zugang
zum Datenbanknetz. Der direkte Shiny-Port 3838 ist nur an localhost gebunden.
Der konfigurierte Nginx benötigt externe Konfiguration und Zertifikate
unter `nginx/`; diese Dateien liegen derzeit nicht im Workspace vor.
Für einen unabhängigen App-Test genügt der oben beschriebene `docker run`.

### PostgreSQL vorbereiten und starten

Mit GNU Make, Bash, OpenSSL und Docker Compose v2 lässt sich die Einrichtung aus
der Projektwurzel zusammenfassen:

```bash
make install
```

Vor `make install` das gültige IONOS-Postfachpasswort als SMTP-Secret bereitstellen;
siehe [IONOS-SMTP-Versand](#ionos-smtp-versand). Das Makefile erzeugt dieses
Passwort nicht: Ein zufälliges Passwort würde vom Mailanbieter abgelehnt.

Dies erzeugt nur fehlende lokale PostgreSQL-Passwortdateien, startet PostgreSQL,
wartet auf dessen Healthcheck, führt die Migrationen aus, setzt das ETL-Passwort
und baut/startet ausschließlich die Shiny-App. Der Compose-Nginx wird nicht
gestartet. Stations- und Tagesdaten werden nicht automatisch importiert; siehe
[ETL-Anleitung](../etl/README.md). Der Host-Nginx und dessen TLS-Konfiguration
müssen separat eingerichtet sein.

Vorhandene Secret-Inhalte und Dateiberechtigungen werden nicht überschrieben.
Wenn `.env` oder die Shell externe Pfade über `POSTGRES_ADMIN_PASSWORD_FILE`
oder `POSTGRES_APP_PASSWORD_FILE` festlegt, müssen diese Dateien separat
bereitgestellt werden: `make secrets` erstellt nur die drei Standarddateien
unter `secrets/`, Compose nutzt weiterhin die konfigurierten externen Pfade.
Neue Secrets ändern keine bestehenden Admin-/App-Rollenpasswörter.

### Praktische Beispiele mit Make

Alle folgenden Terminalbefehle werden auf dem Deployment-Server aus der
Projektwurzel ausgeführt. `make` ohne Argument oder `make help` zeigt die Hilfe.
Docker und die benötigten Hostprogramme werden durch das Makefile nicht installiert.

#### Erstinstallation in einem Schritt

```bash
docker compose version
make install
make status
make logs
```

Die Compose-Version muss `up --wait` unterstützen. Bei einem fehlgeschlagenen
Schritt bricht `make install` ab. Nach Beheben der Ursache kann der Aufruf
wiederholt werden; bestehende Secrets und unveränderte Migrationen bleiben erhalten.
Die App wird dabei erneut gebaut und gestartet, das ETL-Passwort erneut gesetzt.
Ein erfolgreicher Healthcheck ersetzt keinen Test der App im Browser.

#### Einrichtung schrittweise prüfen

```bash
make secrets
docker compose config --quiet
make db-up
make migrate
make etl-password
make deploy-app
make status
```

Diese Variante erleichtert die Fehlersuche. `make migrate` und
`make etl-password` starten die Datenbank nicht selbst. Für eine bereits laufende,
eingerichtete Datenbank reicht bei reinen App-Änderungen `make deploy-app`.

#### Gemeinsames Deployment mit Airflow

`make deploy` in diesem Repository ist der gemeinsame Einstieg für bestehende
Installationen: beide Konfigurationen prüfen, Shiny bauen, PostgreSQL mit dem
ETL-Netzwerk-Override starten, Shiny ersetzen und Airflow aktualisieren. Standardmäßig
liegt Airflow unter `../Serveradministration/airflow`; bei Bedarf
`make deploy AIRFLOW_DIR=/absoluter/pfad/Serveradministration/airflow` verwenden.
Der bestehende Compose-Projektname ist `klimahistoriede` (`KLIMA_PROJECT`).

Beide Stacks müssen eingerichtet sein, Airflows `.env` und die versionierten
Airflow-/ETL-Images bereits existieren. Es erfolgen keine Git-Pulls, Migrationen,
Passwortänderungen oder ETL-Image-Builds. Vorher laufende Airflow-Tasks auslaufen
lassen. Die Datenbank kann kurz neu erstellt werden; ihr Datenvolume bleibt erhalten.
Host-Nginx wird nicht verändert. `make check` prüft nur die Konfigurationen.
Airflows Projektname kommt aus seiner eigenen `.env` beziehungsweise dem Default
`hobby-airflow`; Klimahistories Projektname wird nicht an Airflow weitergereicht.

`make deploy-app` ist der bisherige reine App-Ablauf. `make install` verwendet
weiterhin diesen App-Ablauf und initialisiert Airflow nicht. Auch `make db-up`
verwendet den Netzwerk-Override ausdrücklich. Direkte Compose-Aufrufe zum
Neuerstellen der DB müssen ebenfalls beide Dateien verwenden; siehe
Serveradministration/airflow/KLIMAHISTORIE.md. Die übrigen Make-Compose-Ziele benötigen
jetzt ebenfalls das Nachbarrepo mit der Netzwerk-Erweiterung.

#### Codeupdate ohne neue Migrationen

```bash
git status --short
```

Lokale Änderungen vor dem Update prüfen und gegebenenfalls committen oder
bewusst beiseitelegen; keine Dateien oder Secrets auf Verdacht verwerfen.
Wenn der Arbeitsbaum für das Update bereit ist und der Branch einen Upstream hat:

```bash
git pull --ff-only && make deploy
make status
make logs
```

#### Tests vor dem Deployment ausführen

Die Testbefehle und Voraussetzungen sind zentral in
[docs/README.md](../docs/README.md#tests) beschrieben.

`git pull --ff-only` bricht bei auseinanderlaufender Branch-Historie ab,
statt automatisch einen Merge zu erzeugen. Das Makefile holt keinen Git-Code selbst.

#### Codeupdate mit neuen Migrationen

```bash
git pull --ff-only && make build && make migrate && make deploy
make status
make logs
```

Der erste Build prüft, ob das neue Image gebaut werden kann, bevor das Schema
geändert wird. Der Build innerhalb von `make deploy` nutzt anschließend den Cache.
Die laufende alte App bleibt während der Migration aktiv: Für inkompatible
Schemaänderungen ein Wartungsfenster einplanen und die App vorher mit
`docker compose stop shiny-app` stoppen. Bereits angewendete Migrationen nicht
ändern oder umbenennen. Ein fehlgeschlagenes Deployment rollt Migrationen nicht zurück.

`make deploy-app` baut das App-Image (bei unverändertem Code aus dem Build-Cache)
und ersetzt nur den App-Container. PostgreSQL und sein Datenvolume bleiben
unverändert. Bestehende Shiny-Sitzungen werden unterbrochen. `make help` zeigt
alle Ziele. Installationsschritte laufen auch mit `make -j` in fester Reihenfolge;
zusammengehörige Ziele nicht als separate parallele Aufrufe starten.
Zum Beispiel `make db-up && make migrate`, nicht `make -j db-up migrate`.

#### Fehler nach einem Deployment eingrenzen

```bash
make status
make logs
docker compose logs --tail=200 -f shiny-app
```

Den kontinuierlichen Logaufruf mit `Ctrl+C` beenden; dadurch wird der Container
nicht gestoppt. Eine reine Neustartprüfung ohne Codeupdate ist möglich mit:

```bash
docker compose restart shiny-app
```

Dies verwendet das bisherige Image. Für neue Codeänderungen `make deploy` nutzen.
Keine Passwörter oder vollständigen sensiblen Logs veröffentlichen.

#### Datenbank neu aufbauen und Secrets behalten

Ein ausdrücklich gewünschter vollständiger Datenbank-Reset ist separat möglich:

```bash
make db-reset CONFIRM=DELETE_KLIMAHISTORIE_DB
make install
```

**Der Reset löscht alle Daten unwiderruflich.** Er prüft das am PostgreSQL-Container
gemountete Volume und dessen Compose-Labels und entfernt nur `postgres_data`.
Secrets und andere Volumes bleiben erhalten. Ohne eindeutigen vorhandenen
Container bricht er ab. Für neue Passwörter müssen die gewünschten PostgreSQL-
Secret-Dateien nach dem Reset und vor `make install` separat ersetzt werden;
andere Secrets, etwa SMTP-Zugangsdaten, dürfen dabei nicht gelöscht werden.

#### Datenbank neu aufbauen und neue lokale DB-Secrets erzeugen

**Nur für einen bewusst gewünschten vollständigen Neuaufbau, nicht für ein
normales Update oder einen bloßen Verbindungsfehler.** Bei externen Secret-Pfaden
gilt dieses Beispiel nicht: Dort müssen die tatsächlich gemounteten Dateien
separat verwaltet werden.

```bash
make db-reset CONFIRM=DELETE_KLIMAHISTORIE_DB &&
rm -f -- secrets/postgres_admin_password \
         secrets/postgres_app_password \
         secrets/postgres_etl_password &&
make install
```

Nur diese drei Dateien werden ersetzt; das Verzeichnis `secrets/` niemals
vollständig löschen. `make install` erzeugt neue Zufallspasswörter und die leere
Datenbank übernimmt sie beim Initialisieren. Danach die Daten erneut importieren.

#### Nach der Einrichtung Daten importieren und die App lokal testen

Die Imports laufen separat in R und benötigen `climate_etl` mit der
Datei `secrets/postgres_etl_password`. Zuerst den Stationsindex laden, danach
einen begrenzten Tagesdatenimport prüfen und gegebenenfalls den vollständigen
Import starten. Die ausführbaren R-Beispiele stehen in der
[ETL-Anleitung](../etl/README.md).

Für den lokalen App-Start auf demselben Server verwendet `shiny/.Renviron`
hingegen `climate_reader` mit dem absoluten Hostpfad zur
`secrets/postgres_app_password`. Nicht den Containerpfad `/run/secrets/...`
eintragen. Die Unterschiede sind:

| Verwendung | Host | Port | Benutzer | Passwortdatei |
|---|---|---|---|---|
| Shiny im Compose-Container | `postgres` | `5432` | `climate_reader` | `/run/secrets/postgres_app_password` |
| Shiny lokal auf dem Docker-Host | `127.0.0.1` | `5433` | `climate_reader` | Absoluter Hostpfad zum App-Secret |
| ETL lokal auf dem Docker-Host | `127.0.0.1` | `5433` | `climate_etl` | Absoluter Hostpfad zum ETL-Secret |

Separate R-Konsolen für App und ETL verwenden: Die lokale App liest
`shiny/.Renviron` und überschreibt die Datenbankeinstellungen ihrer Sitzung.
Ein erfolgreicher ETL-Login bestätigt nicht automatisch den App-Login.

### Alternative: Erstinstallation ohne Make

Vor dem ersten Start drei unterschiedliche Passwortdateien anlegen, beispielsweise
auf dem Deployment-Server aus der Projektwurzel:

```bash
mkdir -p secrets
chmod 700 secrets
openssl rand -hex 32 > secrets/postgres_admin_password
openssl rand -hex 32 > secrets/postgres_app_password
openssl rand -hex 32 > secrets/postgres_etl_password
chmod 444 secrets/postgres_admin_password secrets/postgres_app_password
chmod 600 secrets/postgres_etl_password
docker compose config --quiet
docker compose up -d postgres
bash db/migrate.sh
bash db/set-etl-password.sh
docker compose up -d --build shiny-app
```

Dieses Beispiel gilt nur für eine Erstinstallation; vorhandene Passwortdateien
nicht überschreiben. Die ausführliche Anleitung zeigt eine Variante, die nur
fehlende Dateien erzeugt.

Die Dateien sind aus Git und dem Image ausgeschlossen. Alternativ können ihre
Pfade über `.env` gemäß `.env.example` auf Dateien außerhalb des Repositories
zeigen. Passwörter niemals in `.env` eintragen oder im Chat teilen.
Lokale Compose-Secrets sind schreibgeschützte Dateimounts, kein verschlüsselter
Secret-Speicher. Das Host-Verzeichnis bleibt privat (700); die gemounteten Dateien
müssen für die unterschiedlichen Container-UIDs lesbar sein. Bei anderen
Deployment-Plattformen deren Secret-Management verwenden.

Shiny wartet beim Start auf den PostgreSQL-Healthcheck. Dieser prüft die
Serverbereitschaft, nicht die Anwendungsauthentifizierung. Die App bekommt nur
das Passwort für `climate_reader`, nicht das Adminpasswort. Verbindungsparameter:

| Parameter | Wert |
|---|---|
| `PGHOST` | `postgres` |
| `PGPORT` | `5432` |
| `PGDATABASE` | `klimahistorie` |
| `PGUSER` | `climate_reader` |
| `DB_PASSWORD_FILE` | `/run/secrets/postgres_app_password` |

Die R-App baut beim Start einen gemeinsamen `pool` mit `RPostgres` auf und liest
das Lesebenutzer-Passwort aus der Secret-Datei. Fehlende Teilkonfiguration oder
fehlgeschlagene Anmeldung bricht den Start ab; ohne sämtliche DB-Einstellungen
ist ein lokaler Start ohne Datenbank möglich. Der Pool wird beim App-Stop geschlossen,
nicht beim Ende einzelner Sitzungen. Er prüft Verbindungen bei jeder Entnahme und
ersetzt ungültige Verbindungen. Die Ansichten benötigen die Tabellen und View aus
den Migrationen sowie anschließend über ETL importierte Stations- und Tagesdaten.
Es wird kein passwortloser Zugriff eingerichtet. Die Host-Anmeldung verwendet
SCRAM-SHA-256; das interne Docker-Netz allein ist keine TLS-Verschlüsselung.
Für hostübergreifende oder strengere Sicherheitsanforderungen zusätzlich TLS
mit Zertifikatsprüfung konfigurieren.

Beim erstmaligen Initialisieren eines leeren Volumes legt das Init-Skript den
Lesenutzer an. Er kann vorhandene Tabellen im Schema `public` lesen und erhält
Leserechte auf künftige Tabellen, die `postgres` dort erstellt. Bei anderen
Tabellenbesitzern oder Schemas die Grants und Default Privileges gezielt ergänzen.
Der ETL-Schreibnutzer und die fachlichen Tabellen werden durch die anschließend
auszuführenden Migrationen angelegt, nicht durch das PostgreSQL-Init-Skript selbst.

Das Init-Skript läuft nicht erneut auf bestehenden Datenvolumes. Das Austauschen
einer Passwortdatei ändert deshalb kein bestehendes Datenbankpasswort; Rotation
erfordert zusätzlich eine kontrollierte Rollenänderung in PostgreSQL.
Das Volume bleibt beim Neuerstellen des Containers und bei `docker compose down`
erhalten. **Nicht `docker compose down -v` verwenden**, wenn die Daten erhalten
bleiben sollen. Regelmäßige externe Backups und Wiederherstellungstests sind
vor einem produktiven Betrieb erforderlich; ein Volume ist kein Backup.
PostgreSQL-Major-Upgrades benötigen eine geplante Migration, nicht bloß einen
neuen Image-Tag. Auch bei gepinntem Digest Sicherheitsupdates bewusst einspielen.

Ein öffentlicher Betrieb benötigt einen HTTPS-Reverse-Proxy mit
WebSocket-Unterstützung und passenden Timeouts. Bei mehreren App-Instanzen
muss das Routing Shiny-Sitzungen berücksichtigen. Der direkte Start verwendet
einen R-Prozess pro Container; rechenintensive Aufgaben können alle Sitzungen
dieses Prozesses blockieren. Lastverteilung und Hintergrundaufgaben sind nicht
Teil dieses Docker-Umbaus. In der Basis-Compose-Konfiguration ist der
E-Mail-Versand aktiviert; beim lokalen R-Start bleibt er ohne entsprechende
SMTP-Umgebungsvariablen deaktiviert.

### IONOS-SMTP-Versand

Die Variablen und Sicherheitsgrenzen sind in
[shiny/README.md](../shiny/README.md#kontaktformular-ionos-smtp) beschrieben.
`curl` ist bereits im Laufzeit-Lockfile enthalten. Die Basisdatei
`docker-compose.yml` aktiviert den Versand mit `info@klimahistorie.de` als
Absender und Empfänger über `smtp.ionos.de:465`. `make install` und `make deploy`
übernehmen diese Konfiguration automatisch; ein SMTP-Override ist nicht nötig.

Das gültige IONOS-Postfachpasswort ausschließlich in
`secrets/contact_smtp_password` speichern: genau eine nichtleere Zeile, ohne
zusätzliche Anführungszeichen oder `PASSWORD=`. Die Datei nicht in Git aufnehmen,
nicht ausgeben und nicht durch ein zufällig erzeugtes Passwort ersetzen.
Eine vorhandene Datei nicht ohne bewusste Passwortänderung überschreiben.

Auf dem Deployment-Server aus der Projektwurzel die Datei in einem Editor
anlegen bzw. bearbeiten und anschließend deren Rechte setzen:

```bash
mkdir -p secrets
chmod 700 secrets
# Die Datei vorher im Editor mit dem gültigen Postfachpasswort speichern.
sudo chown 10001:10001 secrets/contact_smtp_password
sudo chmod 400 secrets/contact_smtp_password
docker compose config --quiet
make deploy
make status
make logs
```

UID/GID `10001:10001` ist der App-Benutzer im Container. Modus `400` erlaubt nur
ihm das Lesen; das private Verzeichnis verhindert Zugriff anderer Host-Benutzer.
Bei Rootless Docker oder User-Namespace-Remapping muss die Host-UID entsprechend
angepasst werden. File-backed Compose-Secrets werden schreibgeschützt gemountet;
`uid`/`mode` in Compose ersetzen bei diesen Bind-Mounts nicht die Host-Dateirechte.

Die App liest das Secret unter `/run/secrets/contact_smtp_password`. Ein anderer
Host-Dateipfad kann mit `CONTACT_SMTP_PASSWORD_FILE` in `.env` eingestellt werden.
Die übrigen optionalen Einstellungen stehen in `.env.example`; dort gehören
keine Passwortwerte hinein. Bereits gesetzte Werte in `.env` oder der Shell
überschreiben die Compose-Defaults und müssen gegebenenfalls angepasst werden.
Das vorhandene `docker-compose.smtp.yml` bleibt als kompatibles Override erhalten.

Mit `CONTACT_SMTP_ENABLED=false` in `.env` kann der Versand deaktiviert werden.
Der konfigurierte Secret-Mount bleibt dabei erforderlich; für ein Deployment ohne
SMTP-Datei muss auch dieser Mount durch eine separate Compose-Anpassung entfallen.
Ausgehender DNS-Zugriff und TCP zu `smtp.ionos.de:465` (alternativ `587`) müssen
möglich sein. Nach Einrichtung eine einzelne Testnachricht über das Formular
senden und die Zustellung sowie Antworten über `Reply-To` prüfen. Eine erfolgreiche
SMTP-Übergabe bestätigt noch nicht die endgültige Zustellung.

## Stand der Prüfung

Die 85 vorhandenen App-Prüfungen bestehen nach dem Umbau. Das Basisimage und
sein Digest wurden über Docker Hub geprüft. Der vollständige Image-Build war
in der Entwicklungsumgebung wegen Timeouts zu den Ubuntu-Paketquellen nicht
abschließbar. Containerstart, HTTP-/Favicon-Abruf, Healthcheck und Read-only-Betrieb
sind deshalb noch nicht praktisch verifiziert und müssen nach einem erfolgreichen
Build geprüft werden.

Die Compose-Konfiguration und das PostgreSQL-Init-Skript wurden geprüft. In einem
isolierten Testcontainer mit temporären Daten funktionierten Initialisierung,
Passwortanmeldung und SELECT als `climate_reader`; INSERT wurde erwartungsgemäß
abgewiesen. Dieser Test hat keine produktive Datenbank oder persistenten Volumes
angelegt. Zusätzlich wurde der echte R-Verbindungspool mit parametrisiertem SELECT,
Read-only-Einstellungen, abgewiesenem INSERT und Wiederverbindung nach Abbruch
geprüft. Die automatisierten App-Tests wurden um Konfiguration und Pool-Lebenszyklus
ergänzt. Der vollständige Compose-Stack ist weiterhin nicht praktisch geprüft.
