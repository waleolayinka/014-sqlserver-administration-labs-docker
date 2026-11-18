# SQL Server labs in Docker - no cloud, no cost. Needs Docker Desktop and a .env (cp .env.example .env).
#   make up | down | up22 | down22 | reset | status | sql [ON=sql1] | lab N=<1-7> | labs
SHELL     := /bin/bash
# Git Bash on Windows rewrites args that look like Unix paths (/labs/x.sql -> C:/Program Files/Git/labs/x.sql)
# before docker exec sees them; container paths must pass through untouched. No effect on Linux/macOS.
export MSYS_NO_PATHCONV := 1
LAB_DIR   := database/sql-server-2025
COMPOSE   := docker compose --env-file .env -f $(LAB_DIR)/docker-compose.yml
COMPOSE22 := docker compose --env-file .env -f database/sql-server-2022/docker-compose.yml
ON        ?= sql1
N         ?=
RUN       := $(shell date +%Y%m%d%H%M%S)   # one id per make run: lab files that can't be overwritten (certificates) carry it
# sqlcmd inside the container, with the password from the container's own environment (never on this command line).
SQLCMD     = docker exec -i $(1) bash -c '/opt/mssql-tools18/bin/sqlcmd -C -S localhost -U sa -P "$$MSSQL_SA_PASSWORD" -b -I -W "$$@"' sqlcmd $(2)

.PHONY: help up down up22 down22 reset status sql lab labs check-env

help:
	@grep -E '^[a-z0-9-]+:.*#' $(MAKEFILE_LIST) | sed -E 's/:.*# /\t/' | expand -t 12

check-env:
	@[[ -f .env ]] || { echo "no .env - run: cp .env.example .env, then set a strong MSSQL_SA_PASSWORD"; exit 1; }

up: check-env # start sql1 and sql2 (SQL Server 2025) and wait until both answer
	$(COMPOSE) up -d --wait

down: check-env # stop sql1 and sql2 (data and backups kept)
	$(COMPOSE) down

up22: check-env # start sql2022 (SQL Server 2022, for lab 7) and wait until it answers
	$(COMPOSE22) up -d --wait

down22: check-env # stop sql2022 (data kept)
	$(COMPOSE22) down

reset: check-env # stop everything and DELETE all lab data and backups, to start clean
	$(COMPOSE22) down -v
	$(COMPOSE) down -v

status: check-env # containers, health, versions
	@$(COMPOSE) ps; $(COMPOSE22) ps
	@for s in sql1 sql2 sql2022; do docker ps --format '{{.Names}}' | grep -qx $$s || continue; printf "%s: " $$s; \
	  $(call SQLCMD,$$s,-h -1 -W -Q "SET NOCOUNT ON; SELECT @@VERSION") 2>&1 | head -1; done

sql: check-env # interactive sqlcmd: make sql [ON=sql2|sql2022]
	docker exec -it $(ON) bash -c '/opt/mssql-tools18/bin/sqlcmd -C -S localhost -U sa -P "$$MSSQL_SA_PASSWORD"'

lab: check-env # run one lab: make lab N=1 (each step runs on the instance its file names: -sql1- / -sql2- / -sql2022-)
	@[[ -n "$(N)" ]] || { echo "usage: make lab N=<1-7>"; exit 2; }
	@set -e; files=$$(ls $(LAB_DIR)/labs/0$(N)*.sql 2>/dev/null | sort); [[ -n "$$files" ]] || { echo "no lab $(N)"; exit 2; }; \
	for f in $$files; do b=$$(basename $$f); on=$$(grep -oE 'sql2022|sql[12]' <<< "$$b" | head -1); \
	  docker ps --format '{{.Names}}' | grep -qx $$on || { echo "$$on isn't running - make up$$([[ $$on == sql2022 ]] && echo 22)"; exit 1; }; \
	  echo; echo "=================== $$b  (on $$on)"; \
	  $(call SQLCMD,$$on,-v RUN=$(RUN) -i /labs/$$b); done

labs: # list the labs
	@for f in $(LAB_DIR)/labs/*.sql; do printf "%-44s %s\n" "$$(basename $$f)" "$$(sed -n 's/^-- LAB: //p' $$f | head -1)"; done
