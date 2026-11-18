# Docker-with-database

Hands-on SQL Server 2025 administration labs in Docker - no cloud account and no cost. Two Developer-edition
instances share a network and a backup volume, so the labs can do what a DBA does across servers: restore an
encrypted database elsewhere, build an availability group, fail it over.

```
make up          # start sql1 (localhost:14331) and sql2 (localhost:14332), wait until healthy
make labs        # list the labs
make lab N=1     # run one - each lab cleans up its previous run, so it can be repeated
make sql         # sqlcmd on sql1 (ON=sql2 for the other)
make status      # containers and versions
make up22        # SQL Server 2022 as sql2022 (localhost:14330) - only lab 7 needs it; make down22 stops it
make down        # stop (data kept)   |   make reset: stop and delete all lab data and backups
```

First time: `cp .env.example .env` and set a strong `MSSQL_SA_PASSWORD` (`.env` is git-ignored).
Needs Docker Desktop and `make` (Git Bash on Windows works).

## The labs

Each lab is plain T-SQL under [database/sql-server-2025/labs](database/sql-server-2025/labs); the file name says
which instance a step runs on (`-sql1-` / `-sql2-`), and `make lab` runs them in order. Read the comments at the top
of each file first: they explain what to look for. [docs/ADR.md](docs/ADR.md) has a decision record per lab
(context, decision, consequences, proof) and tracks which labs are done.

| Lab | What it proves | Worth saying in an interview |
|---|---|---|
| 1. TDE | Encrypt a database, back up the **certificate and private key**, restore on sql2: refused without the certificate (33111), works with it | The key chain (master key -> certificate -> DEK); tempdb is encrypted too; never drop a certificate that ever protected a DEK - and overwriting a TDE backup file `WITH INIT` reads the old backup, which needs its old certificate |
| 2. Backup chain + PITR | Full -> differential -> log; a `DELETE` without `WHERE`; restore to the moment before it with `STOPAT` | FULL recovery model; restore order with `NORECOVERY`; `CHECKSUM` + `VERIFYONLY`; the LSN chain in `msdb.dbo.backupset` |
| 3. Query Store | A parameter-sniffing regression (one clinic owns 99.9 % of rows): seek+lookup plan ~78x the reads of a scan; force the good plan | Find regressions in Query Store, force a plan without code changes, then fix the cause; 2022+ parameter-sensitive plans |
| 4. CDC | Capture inserts/updates/deletes; stop the capture job and the log is held (`log_reuse_wait_desc = REPLICATION`) | CDC = capture + cleanup Agent jobs; a stalled change feed grows the log; AWS DMS reads SQL Server changes the same way |
| 5. SQL Server 2025 | Optimized locking (5,000 KEY locks -> 1 XACT lock, needs ADR), native `JSON` type + JSON index, `REGEXP_LIKE`, `VECTOR` + `VECTOR_DISTANCE` | ADR is a prerequisite; embeddings of patient text are PHI too |
| 6. Availability group | A read-scale AG (`CLUSTER_TYPE = NONE`) with certificate-authenticated endpoints, automatic seeding, a read-only secondary; then a manual failover and back to sync | Sync vs async commit, readable secondaries, why automatic failover needs a cluster manager (WSFC / Pacemaker), and the documented manual failover |
| 7. Upgrade 2022 -> 2025 | CHECKDB, back up on sql2022, restore on sql1 (watch the internal upgrade steps 957 -> 998), baseline at compatibility 160, raise to 170, compare plans in Query Store; then a 2025 backup is refused on 2022 (3169) | Restore upgrades and there is no way back - the fallback is decided before; raise the compatibility level separately, with Query Store as the safety net; flush Query Store (`sp_query_store_flush_db`) before the backup or its newest statistics stay behind |

Lab 6's failover follows Microsoft's documented order for a read-scale AG - old primary
`REQUIRED_SYNCHRONIZED_SECONDARIES_TO_COMMIT = 1` + `OFFLINE`, target `FORCE_FAILOVER_ALLOW_DATA_LOSS`, old primary
`SET (ROLE = SECONDARY)` + `HADR RESUME` - and shows its two traps: demoting a running primary fails (41104), and the
new primary refuses commits (988) until a synchronized secondary is back. Zero data loss costs availability.

Some labs use the sqlcmd variable `$(RUN)` (a fresh id per run, for files that can't be overwritten). `make lab`
passes it; to run a file by hand in SSMS or Azure Data Studio, turn on **SQLCMD mode** and add `:setvar RUN 1`.
An editor's plain T-SQL checker underlines `$(RUN)` - that is expected.

Tested on SQL Server 2025 RTM-CU11 (17.0.5065.9) and 2022 RTM-CU25 (16.0.4255.1), 2026-11-18: all seven labs pass,
each twice in a row.

## Where the files are

Backups and certificates written by the labs go to `/var/opt/mssql/backup` inside the containers. That path is the
Docker volume `mssql-lab-backups`, mounted in sql1, sql2 and sql2022, which is how a file written on one instance is
read on another (lab 1's certificate, lab 7's backups).

```
SQL script:     /var/opt/mssql/backup/lab1-<run>-TDE_Cert.cer
Docker volume:  mssql-lab-backups
Docker VM:      /var/lib/docker/volumes/mssql-lab-backups/_data/
Windows:        \\wsl.localhost\docker-desktop\mnt\docker-desktop-disk\data\docker\volumes\mssql-lab-backups\_data\
```

To look at them:

```bash
MSYS_NO_PATHCONV=1 docker exec sql1 ls -l /var/opt/mssql/backup/      # from inside a container
ls -l //wsl.localhost/docker-desktop/mnt/docker-desktop-disk/data/docker/volumes/mssql-lab-backups/_data   # from Windows (Git Bash)
MSYS_NO_PATHCONV=1 docker cp sql1:/var/opt/mssql/backup/<file> .       # copy one to the current folder
```

Or in Docker Desktop: **Volumes** > **mssql-lab-backups** > **Stored data**. Browse, but don't edit or delete files
there; SQL Server owns them. `make reset` deletes the volume.

Each instance's database files (`.mdf`, `.ldf`) are in its own volume, under `data/`: `sql-server-2025_sql1_data`,
`sql-server-2025_sql2_data` and `sql-server-2022_sql2022_data`. Swap the volume name in the Windows path to browse
them.

On Windows, Git Bash rewrites arguments that look like Unix paths (`/var/opt/...` becomes
`C:/Program Files/Git/var/opt/...`), so prefix `docker exec` and `docker cp` commands with `MSYS_NO_PATHCONV=1`. The
Makefile already sets it.

## SQL Server 2022

`database/sql-server-2022/` runs the 2022 instance for lab 7; it shares the backup volume `mssql-lab-backups` with
the 2025 instances and reads its password from the same `.env`.
