# Auf dem Deployment-Server aus der Projektwurzel aufrufen.
# Voraussetzungen: GNU Make, Bash, OpenSSL und Docker Compose v2 mit --wait.
# Dieses Makefile verwaltet PostgreSQL, Shiny und Airflow, niemals den Host-Nginx.
SHELL := /bin/bash
# Bei Fehlern, unbekannten Shell-Variablen oder fehlgeschlagenen Pipelines abbrechen.
.SHELLFLAGS := -eu -o pipefail -c
# Ein Aufruf ohne Ziel zeigt Hilfe und verändert nichts.
.DEFAULT_GOAL := help
# Die Reset-Bestätigung an das Skript weitergeben, nicht als Shell-Code einsetzen.
export CONFIRM

PROJECT_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
AIRFLOW_DIR ?= $(abspath $(PROJECT_DIR)/../Serveradministration/airflow)
KLIMA_PROJECT ?= klimahistoriede
COMPOSE = docker compose --project-directory "$(PROJECT_DIR)" -p "$(KLIMA_PROJECT)" -f "$(PROJECT_DIR)/docker-compose.yml" -f "$(AIRFLOW_DIR)/klimahistorie-network.override.yaml"
# Klimahistories exportierten Projektnamen nicht an Airflow weiterreichen.
AIRFLOW_COMPOSE = env -u COMPOSE_PROJECT_NAME docker compose --project-directory "$(AIRFLOW_DIR)" --env-file "$(AIRFLOW_DIR)/.env" -f "$(AIRFLOW_DIR)/compose.yaml" -f "$(AIRFLOW_DIR)/compose.klimahistorie.yaml"
export COMPOSE_PROJECT_NAME := $(KLIMA_PROJECT)

# Ziele sind Aktionen; gleichnamige Dateien dürfen ihre Ausführung nicht verhindern.
.PHONY: help secrets db-up migrate etl-password test test-unit test-browser install build deploy deploy-app app-up check airflow-up status logs db-reset

help:
	@printf '%s\n' \
	  'make install       DB-Secrets anlegen, PostgreSQL starten, migrieren, App deployen' \
	  'make deploy        App bauen, ETL-Netz sichern, Shiny und Airflow deployen' \
	  'make deploy-app    Nur App bauen und ersetzen (DB bleibt unverändert)' \
	  'make check         Beide Compose-Konfigurationen prüfen' \
	  'make secrets       Nur fehlende lokale PostgreSQL-Secrets erzeugen' \
	  'make db-up         PostgreSQL starten und auf Bereitschaft warten' \
	  'make migrate       Ausstehende Migrationen anwenden' \
	  'make etl-password  ETL-Rollenpasswort aus dem gemounteten Secret setzen' \
	  'make build         Nur das App-Image bauen' \
	  'make test          Unit- und Browser-Tests ausführen' \
	  'make test-unit     Nur testthat-Unit-Tests ausführen' \
	  'make test-browser  Nur Browser-Tests ausführen' \
	  'make status        Containerstatus anzeigen' \
	  'make logs          Letzte App- und DB-Logs anzeigen' \
	  'make db-reset CONFIRM=DELETE_KLIMAHISTORIE_DB' \
	  '                   Nur das PostgreSQL-Datenvolume unwiderruflich löschen'

# Nur fehlende Standarddateien erzeugen; vorhandene Passwörter bleiben erhalten.
# Externe Compose-Secret-Pfade müssen separat bereitgestellt werden.
# Neue Dateien ändern keine Rollenpasswörter einer bereits initialisierten DB.
secrets:
	bash docker/create-db-secrets.sh

# Auf den Healthcheck warten, bevor Migrationen oder App-Starts folgen.
# Es wird nur postgres gestartet, nicht der zusätzliche Compose-Nginx.
db-up:
	$(COMPOSE) up -d --no-deps --wait --wait-timeout 120 postgres

# Benötigt eine laufende DB. Unveränderte angewendete Migrationen werden übersprungen.
# Bereits angewendete SQL-Dateien nicht nachträglich ändern; neue Migration anlegen.
migrate:
	bash db/migrate.sh

# Erst nach migrate: Die Rolle climate_etl entsteht in Migration 003.
# Das Skript liest das Secret im Container, ohne das Passwort auszugeben.
etl-password:
	bash db/set-etl-password.sh

# Rekursive Aufrufe sichern die Reihenfolge auch bei make -j; Fehler stoppen den Ablauf.
# Keine automatische Löschung, Passwortrotation für Admin/App oder DWD-Datenimporte.
# Wiederholungen sind möglich, starten die App aber neu und setzen das ETL-Passwort.
install:
	$(MAKE) secrets
	$(MAKE) db-up
	$(MAKE) migrate
	$(MAKE) etl-password
	$(MAKE) deploy-app

# Nur das Image bauen; laufende Container bleiben bis zum Deployment unverändert.
# Docker nutzt den Build-Cache. Neue R-Pakete müssen im Runtime-Lockfile stehen.
build:
	$(COMPOSE) build shiny-app

# Führen die im Repository vorhandenen Teststarter aus und brechen bei Fehlern ab.
# testthat muss in der aktiven R-Umgebung verfügbar sein (z. B. via renv::restore()).
test: test-unit test-browser

test-unit:
	Rscript shiny/tests/testthat.R

test-browser:
	Rscript shiny/tests/browser.R

# Zuerst beide Konfigurationen prüfen und bauen; Reihenfolge auch bei make -j sichern.
# PostgreSQL behält den ETL-Netzwerk-Override. Keine Migrationen oder Image-Builds für ETL.
deploy:
	$(MAKE) check
	$(MAKE) build
	$(MAKE) db-up
	$(MAKE) app-up
	$(MAKE) airflow-up

deploy-app:
	$(MAKE) build
	$(MAKE) app-up

app-up:
# Nur Shiny ersetzen; bestehende Sitzungen werden unterbrochen.
	$(COMPOSE) up -d --no-deps --force-recreate --wait --wait-timeout 120 shiny-app

check:
	$(COMPOSE) config --quiet
	$(AIRFLOW_COMPOSE) config --quiet

airflow-up:
	$(AIRFLOW_COMPOSE) up -d --wait --wait-timeout 300

# Auch gestoppte Container anzeigen; keine Änderungen am Deployment.
status:
	$(COMPOSE) ps -a postgres shiny-app

# Begrenzte Ausgabe statt dauerhaftem Follow-Modus; Logs können interne Details enthalten.
logs:
	$(COMPOSE) logs --tail=100 postgres shiny-app

# Gefährliche Aktion, niemals Abhängigkeit von install oder deploy!
# Nur mit CONFIRM=DELETE_KLIMAHISTORIE_DB: geprüftes postgres_data-Volume löschen.
# Secrets bleiben bestehen; danach make install und Datenimporte erneut ausführen.
db-reset:
	@bash docker/reset-db.sh
