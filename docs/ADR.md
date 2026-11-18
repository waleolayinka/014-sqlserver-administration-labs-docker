# Architecture Decision Records - SQL Server labs

One record per lab: the problem it addresses, the decision a DBA makes, what that decision costs, and how the lab
proves it. Read the lab's `.sql` file alongside its record; the file comments explain each step.

| ADR | Lab | Status | Run with |
|---|---|---|---|
| [ADR-001](#adr-001-encrypt-data-at-rest-with-tde-and-back-up-the-certificate-separately) | 1. TDE | Done | `make lab N=1` |
| [ADR-002](#adr-002-full-recovery-model-with-a-full--differential--log-backup-chain) | 2. Backup chain + PITR | Done | `make lab N=2` |
| [ADR-003](#adr-003-query-store) | 3. Query Store | Done | `make lab N=3` |
| [ADR-004](#adr-004-change-data-capture) | 4. CDC | Done | `make lab N=4` |
| [ADR-005](#adr-005-sql-server-2025-features) | 5. SQL Server 2025 | Done | `make lab N=5` |
| [ADR-006](#adr-006-read-scale-availability-group) | 6. Availability group | Done | `make lab N=6` |
| [ADR-007](#adr-007-upgrade-2022--2025) | 7. Upgrade 2022 -> 2025 | Done | `make up22`, then `make lab N=7` |

Status values: **Not started** -> **Done** (lab run, outcome checked, record filled in).

---

## ADR-001: Encrypt data at rest with TDE, and back up the certificate separately

- **Lab:** 1 - [01a-sql1-tde-encrypt.sql](../database/sql-server-2025/labs/01a-sql1-tde-encrypt.sql) (sql1),
  [01b-sql2-tde-restore.sql](../database/sql-server-2025/labs/01b-sql2-tde-restore.sql) (sql2)
- **Status:** Done - 2026-11-18

### Context
`PatientsTDE` holds patient data (names, MRNs). The data and log files, and every backup of them, must be unreadable
if someone copies them off the server. Backups also need to be restorable on a different server, for disaster
recovery or a migration.

### Decision
1. Use **Transparent Data Encryption** with the key chain:
   database master key (in `master`) -> server certificate (in `master`) -> database encryption key (AES-256, in the
   database).
2. Right after creating the certificate, **back up the certificate with its private key** (`.cer` + `.pvk`, the
   private key protected by a password). Store these **apart from the database backups**.
3. **Never drop a certificate** that has ever protected a database encryption key. Old backups, and tempdb, may still
   need it. In the lab, each run creates a new certificate, `TDE_Cert_<run id>`, and keeps the old ones.
4. Each server has its **own master key and password**. Only the certificate moves between servers.

### Consequences
- Pro: the files and backups are encrypted with no application changes.
- Con: **tempdb is encrypted too** as soon as any database on the instance uses TDE, which costs a little CPU for
  every workload on that instance.
- Con: losing the certificate and private key means losing every backup it protected. The certificate backup is now
  as important as the data backup.
- Con: restoring on another server requires the certificate on that server first, which is an extra DR step to
  document and rehearse.
- Note: overwriting a TDE backup file `WITH INIT` reads the old backup header, so the old certificate must still
  exist. This is another reason to never drop certificates.

### Proof (what the lab shows)
| Step | Expected result |
|---|---|
| Encrypt `PatientsTDE` on sql1 | `PatientsTDE` and `tempdb` both show `ENCRYPTED`, AES 256 |
| Back up the certificate + key, then the database | `lab1-<run>-TDE_Cert.cer`, `.pvk` and `-PatientsTDE.bak` in `/var/opt/mssql/backup` |
| Restore on sql2 **without** the certificate | Refused: 3013, caused by **33111** (no certificate with that thumbprint) |
| Restore the certificate on sql2 from `.cer` + `.pvk`, restore again | Works; sql2 reads all 3 patient rows |

### Takeaway
A TDE backup is only as good as the certificate backup. Back up both, store them separately, and rehearse the
restore on another server.

---

## ADR-002: FULL recovery model with a full + differential + log backup chain

- **Lab:** 2 - [02-sql1-backup-chain-pitr.sql](../database/sql-server-2025/labs/02-sql1-backup-chain-pitr.sql) (sql1)
- **Status:** Done - 2026-11-18

### Context
`Clinic` takes continuous writes. A user mistake (here, `DELETE` without `WHERE`) must be reversible to the moment
before it happened, not just to last night's backup. Restores must also be reasonably fast and the backups
trustworthy.

### Decision
1. Set the database to the **FULL recovery model**. Without it there are no log backups, and so no point-in-time
   restore.
2. Take three kinds of backup:
   - **Full**: the base every restore starts from.
   - **Differential**: everything changed since the last full. A restore uses only the latest one, which skips all
     log backups taken before it and shortens the restore.
   - **Log**: an unbroken chain after the differential. Logs are the only backups that allow `STOPAT`.
3. Take every backup `WITH CHECKSUM`, and check backups with `RESTORE VERIFYONLY ... WITH CHECKSUM`.
4. Recover **to a new database** (`Clinic_PITR`) rather than over the damaged one. The good rows can then be copied
   back, and the live database stays available meanwhile.
5. Restore order: full `NORECOVERY` -> latest differential `NORECOVERY` -> each log `NORECOVERY` -> last log
   `STOPAT = <time> , RECOVERY`.

### Consequences
- Pro: recovery to any moment covered by the log chain. Data loss is limited to the interval between log backups.
- Con: log backups must run on a schedule. Under FULL, the log can't be reused until it is backed up, so a missed
  schedule makes the log file grow.
- Con: a single missing or damaged log backup breaks the chain; nothing after the gap can be restored. The LSNs in
  `msdb.dbo.backupset` show whether the chain is continuous.
- Con: `STOPAT` needs the exact time of the mistake, in the **server's local time**.
- Note: full + differential alone can restore only to the moment the differential finished, not to a point in time.

### Proof (what the lab shows)
| Step | Rows in `Clinic` | Backup |
|---|---|---|
| Insert "before full" | 3 | Full |
| Insert "after full" | 6 | Differential |
| Insert "after diff" | 9 | Log 1 |
| Insert "just before the mistake", note `@stopat` | 11 | - |
| `DELETE FROM dbo.visit` | 0 | Log 2 |

Result: `Clinic` has **0** rows; `Clinic_PITR` (restored with `STOPAT = @stopat`) has all **11**. The backup history
lists types D (full), I (differential) and L (log) with continuous LSNs.

### Takeaway
Point-in-time recovery depends on log backups: FULL recovery model, an unbroken log chain, and checksums. The
differential is optional and only shortens the restore.

---

## ADR-003: Query Store

- **Lab:** 3 - [03-sql1-query-store-sniffing.sql](../database/sql-server-2025/labs/03-sql1-query-store-sniffing.sql) (sql1)
- **Status:** Done - 2026-11-18

### Context
In `QSLab`, `dbo.orders` is heavily skewed: clinic 1 has 100,000 orders, and clinics 2-101 have one each. The
procedure `dbo.orders_by_clinic @clinic` is compiled once, and the cached plan is built for whichever parameter value
came first (**parameter sniffing**). If a small clinic comes first, the plan is an index seek + key lookup, which is
fine for 1 row and very expensive for 100,000. Performance then depends on which value happened to compile the plan,
and the procedure regresses without any code or data change. The DBA needs to see the regression, fix it quickly
without a deployment, and then fix the cause.

### Decision
1. Turn on **Query Store** (`READ_WRITE`, capture mode `ALL` in the lab) so every plan is kept with its runtime
   statistics (executions, logical reads, duration).
2. Find the regression in Query Store: **one query, two plans**, and compare reads per execution.
3. **Force the good plan** with `sp_query_store_force_plan` (here, the scan) as the immediate fix. No code change and
   no deployment are needed, and it survives recompiles and restarts.
4. Treat forcing as a temporary measure, then **fix the cause**: a covering index (`clinic_id` INCLUDE `amount`),
   statistics, `OPTIMIZE FOR`, or the 2022+ **parameter-sensitive plan (PSP) optimization**.
   The lab turns PSP off (`PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = OFF`) to show the classic problem.

### Consequences
- Pro: regressions are visible after the fact, with history, and can be fixed in seconds.
- Pro: a forced plan stays in place across recompiles; `is_forced_plan = 1` records it.
- Con: Query Store uses space and some overhead; capture mode `ALL` suits a lab, while `AUTO` is the usual production
  setting.
- Con: a forced plan is fixed even if data changes later and a different plan would be better. If the plan becomes
  invalid (for example, an index it uses is dropped), forcing fails: check `force_failure_count` and
  `last_force_failure_reason_desc`.
- Con: forcing hides the cause. Unforce (`sp_query_store_unforce_plan`) once the real fix is in.

### Proof (what the lab shows)
| Step | Expected result |
|---|---|
| Compile for clinic 2, then run for clinic 1 three times | Plan 7, **seek + lookup**: 4 executions, **225,133** average logical reads |
| `sp_recompile`, then run for clinic 1 three times | Plan 8 for the same query, **scan**: 3 executions, **2,872** average logical reads (**~78x fewer**) |
| Force the scan plan | `2. forced plan 8 for query 6` |
| Recompile and run for clinic 2 again | Plan 8 `is_forced_plan = 1`, `force_failure_count = 0`; both clinics return correct results (1 / 100,000 orders) |

Plan 7's average includes the one clinic-2 execution (1 row), so its true cost for clinic 1 alone is even higher.
Plan and query ids come from the 2026-11-18 run and vary between runs.

### Takeaway
Query Store shows the history of plans for each query. Use it to find a regression, force the good plan as an
immediate fix, then fix the cause and unforce.

---

## ADR-004: Change Data Capture

- **Lab:** 4 - [04-sql1-cdc.sql](../database/sql-server-2025/labs/04-sql1-cdc.sql) (sql1)
- **Status:** Done - 2026-11-18

### Context
Downstream systems (ETL, a data warehouse, AWS DMS) need every insert, update and delete on `dbo.appointment`
without querying the whole table or changing the application. Any solution that reads the transaction log affects
how quickly the log can be reused, which matters for disk space on the production server.

### Decision
1. Use **Change Data Capture**: `sp_cdc_enable_db`, then `sp_cdc_enable_table` with `@supports_net_changes = 1`
   (requires a primary key).
2. CDC runs as two **SQL Agent** jobs, so Agent must be running:
   - **capture**: reads the log into `cdc.dbo_appointment_CT` every 5 seconds (`pollinginterval`).
   - **cleanup**: deletes changes older than the retention, 4,320 minutes (3 days) by default.
3. Consumers read with `cdc.fn_cdc_get_all_changes_<capture instance>` between LSNs; `N'all update old'` returns both
   the before and after images of an update.
4. **Monitor** the change feed: `log_reuse_wait_desc`, `sys.dm_cdc_log_scan_sessions` (latency),
   `sys.dm_cdc_errors`, and an alert when the capture job isn't running.

### Consequences
- Pro: complete change history with no triggers or application changes; the same log-based approach AWS DMS uses.
- Con: **the log can't be reused until capture has read it**, even in the SIMPLE recovery model. A stopped or slow
  capture job makes the log grow until the disk fills.
- Con: consumers that fall behind the retention period lose the changes cleanup has deleted.
- Con: extra writes to the change tables, and a dependency on SQL Agent.
- Note: the "update mask evaluation disabled … CLR" message at enable time only affects the optional net-changes
  update mask; capture works normally.

### Proof (what the lab shows)
| Step | Expected result (2026-11-18 run) |
|---|---|
| Enable CDC | Jobs `cdc.CdcLab_capture` (pollinginterval 5) and `cdc.CdcLab_cleanup` (retention 4,320 min) |
| Insert Ada and Ben, update Ada, delete Ben | 5 changes: op 2, 2 (inserts), 3 / 4 (Ada before / after update), 1 (Ben deleted) |
| Stop capture, 20,000 inserts, `CHECKPOINT` | `log_reuse_wait_desc = REPLICATION`, log **80.0 MB (58.8 %)** used |
| Start capture, wait, `CHECKPOINT` | `log_reuse_wait_desc = NOTHING`, log **4.7 MB (3.4 %)** used; **20,005** changes captured (5 + 20,000, none lost) |

### Takeaway
A stopped capture job doesn't lose changes, but it holds the transaction log until it restarts, even in SIMPLE.
Monitor CDC like any other critical job.

---

## ADR-005: SQL Server 2025 features

- **Lab:** 5 - [05-sql1-sql2025-features.sql](../database/sql-server-2025/labs/05-sql1-sql2025-features.sql) (sql1)
- **Status:** Done - 2026-11-18

### Context
SQL Server 2025 (compatibility level **170**) adds engine features that change how a database can be designed:
- less blocking and lock memory for large updates
- JSON stored and validated natively instead of in `nvarchar`
- pattern validation in T-SQL
- vector similarity search for AI workloads

Before using them, a DBA needs to know what each one requires and what it changes. `Lab2025` tests each one against
clinical-style data.

### Decision
1. **Optimized locking**, which requires **Accelerated Database Recovery (ADR)** first:
   `SET ACCELERATED_DATABASE_RECOVERY = ON`, then `SET OPTIMIZED_LOCKING = ON`. A transaction holds one lock on its
   transaction id (XACT) instead of one lock per modified row, and takes row locks only once a row qualifies.
2. Store documents in the native **`JSON` type**, which is validated on insert, and add a **JSON index** on the paths
   queries filter by (`$.mrn`, `$.ward`).
3. Validate formats in the database with **`REGEXP_LIKE`** (here, MRNs must match `^MRN-[0-9]{5}$`).
4. Store embeddings in the **`VECTOR(n)`** type and rank by **`VECTOR_DISTANCE('cosine', ...)`** for semantic search.
   Treat embeddings of patient text as **PHI**, with the same encryption, access control and audit as the source text.
5. The lab runs each new-syntax step in its own TRY/CATCH, so a feature a build keeps behind `PREVIEW_FEATURES` is
   reported rather than stopping the lab.

### Consequences
- Pro: optimized locking removes thousands of row locks per transaction, which means less lock memory, less lock
  escalation and less blocking.
- Con: optimized locking depends on ADR, which keeps row versions in the database (the persistent version store),
  so the data file grows and needs monitoring.
- Pro: the JSON type rejects malformed documents at write time rather than at read time.
- Con: new features require compatibility level 170, and some may need `PREVIEW_FEATURES` depending on the build.
  Raise the compatibility level deliberately (see ADR-007).
- Con: vectors are only as useful as the embedding model that produced them, and they carry the same sensitivity as
  the text they came from.

### Proof (what the lab shows)
| Step | Expected result (2026-11-18 run) |
|---|---|
| Compatibility level of a new database | **170** |
| Update 5,000 rows, optimized locking **off** | **5,000 KEY X** locks (+ 12 PAGE IX, 1 OBJECT IX, 1 DATABASE S) |
| Turn on ADR, then optimized locking | `adr = 1`, `optimized_locking = 1` |
| Same update, optimized locking **on** | **0 KEY** locks, **1 XACT X** lock (+ 23 PAGE IX, 1 OBJECT IX, 1 DATABASE S) |
| Insert 2 JSON documents, read `$.mrn` and `$.vitals.hr` | MRN-00001 / 72, MRN-00002 / 110 |
| Insert `{not json` | Refused: "JSON text is not properly formatted" |
| `CREATE JSON INDEX ... FOR ('$.mrn', '$.ward')` | Created |
| `REGEXP_LIKE` on `MRN-00001`, `MRN-1`, `mrn-00002` | valid, invalid, invalid (case-sensitive) |
| Cosine distance to a "chest pain"-like query vector | chest pain 0.00056, angina 0.0014, sprained ankle 0.95 |

### Takeaway
Optimized locking replaces thousands of row locks with one transaction lock, and it depends on ADR. JSON, RegEx and
VECTOR move validation and search into the engine; embeddings of patient data are still PHI.

---

## ADR-006: Read-scale availability group

- **Lab:** 6 - [06a](../database/sql-server-2025/labs/06a-sql1-ag-endpoint.sql) through
  [06k](../database/sql-server-2025/labs/06k-sql1-read-after-failover.sql) (sql1 and sql2)
- **Status:** Done - 2026-11-18

### Context
`AGLab` needs a second, up-to-date copy on another server: to offload reads, and to take over if the primary goes
away. The environment has no Windows Server Failover Cluster, no Pacemaker and no Active Directory domain, so the
replicas can't use a cluster or Windows authentication.

### Decision
1. A **read-scale availability group** with `CLUSTER_TYPE = NONE`: sql1 as primary, sql2 as secondary.
2. **Certificate authentication** between the mirroring endpoints (port 5022, AES encryption). Each replica has its
   own certificate and trusts the other's public certificate through a login mapped to it, so no password crosses
   between the servers.
3. **Synchronous commit**, so a commit on the primary is hardened on the secondary first.
4. **Automatic seeding**: the secondary creates and fills the database itself (`GRANT CREATE ANY DATABASE`), with no
   manual backup and restore. The database must be in the FULL recovery model with a full backup.
5. **Readable secondary** (`ALLOW_CONNECTIONS = ALL`) for read offload.
6. **Manual failover**, in Microsoft's documented order for `CLUSTER_TYPE = NONE`:
   1. Old primary: check that every replica is `SYNCHRONIZED`, set
      `REQUIRED_SYNCHRONIZED_SECONDARIES_TO_COMMIT = 1`, then take the AG `OFFLINE`.
   2. Target: `FORCE_FAILOVER_ALLOW_DATA_LOSS`. Nothing is lost here because the target was synchronized.
   3. Old primary: `SET (ROLE = SECONDARY)`, then `ALTER DATABASE ... SET HADR RESUME`.

### Consequences
- Pro: a readable, synchronized copy with no cluster or domain to build and maintain.
- Con: **no automatic failover**. Every failover is a manual, scripted procedure. Automatic failover needs a cluster
  manager (WSFC on Windows, Pacemaker on Linux).
- Con: synchronous commit adds the network round trip to every commit on the primary.
- Con: with `REQUIRED_SYNCHRONIZED_SECONDARIES_TO_COMMIT = 1`, **the primary refuses commits (988) whenever no
  synchronized secondary is available**. Zero data loss costs availability; set it back to 0 to favour availability.
- Con: `SET (ROLE = SECONDARY)` on a running primary fails with **41104**; the AG must be taken offline first.
- Note: after the failover the next identity value jumped from 5 to **1004**. Identity values are cached, and the
  cache is lost when the primary role moves. Applications must not assume identity values are consecutive.
- Note: the endpoint certificates must be renewed before they expire, or the replicas stop connecting.

### Proof (what the lab shows)
| Step | Expected result (2026-11-18 run) |
|---|---|
| 06a / 06b: certificates and endpoints on both replicas | Endpoint on 5022 on each, certificate auth, AES |
| 06c: create `AGLab` (3 rows) and AG `ag1` on sql1 | AG created: synchronous commit, manual failover, automatic seeding |
| 06d: sql2 joins | Seeded automatically in about **1 s**; sql2 reads **3** rows; a write on sql2 is refused (database is read-only) |
| 06e: 2 more rows on sql1 | sql1 PRIMARY and sql2 SECONDARY, both **SYNCHRONIZED / HEALTHY**, send and redo queues **0** |
| 06f: read on sql2 | **5** rows |
| 06g: demote sql1 | Both SYNCHRONIZED; AG offline on sql1 |
| 06h: promote sql2 | sql2 PRIMARY, sql1 SECONDARY; a write is refused with **988** (no synchronized secondary yet) |
| 06i: sql1 resumes as secondary | Synchronized again after about **1 s** |
| 06j: write on sql2 | Commits: **6** rows, newest id **1004** |
| 06k: read on sql1 | **6** rows, newest id **1004**: the row written on the new primary |

### Takeaway
A read-scale AG gives a synchronized, readable copy without a cluster, but failover is manual. Requiring a
synchronized secondary guarantees zero data loss, at the cost of refusing commits when the secondary is away.

---

## ADR-007: Upgrade 2022 -> 2025

- **Lab:** 7 - [07a](../database/sql-server-2025/labs/07a-sql2022-baseline-backup.sql) (sql2022),
  [07b](../database/sql-server-2025/labs/07b-sql1-restore-upgrade.sql) (sql1),
  [07c](../database/sql-server-2025/labs/07c-sql2022-no-way-back.sql) (sql2022)
- **Status:** Done - 2026-11-18

### Context
`Upgrade22` runs on SQL Server 2022 (16.0.4255.1, compatibility level 160) and must move to SQL Server 2025. The
upgrade must not introduce query regressions, and there must be a known fallback if something goes wrong.

### Decision
1. **Before the upgrade, on 2022:**
   - Turn on Query Store, so the 2022 plans travel with the database as the "before" baseline.
   - Flush Query Store (`sp_query_store_flush_db`). Otherwise the newest runtime statistics are still in memory and
     the backup carries the plans without their numbers.
   - Run `DBCC CHECKDB`. Never upgrade a database that hasn't been checked.
   - Take a `BACKUP ... WITH CHECKSUM`. **This backup is the fallback.**
2. **Upgrade by backup and restore on 2025.** The restore converts the database's internal version (957 to 998).
3. **Keep compatibility level 160 first**, so the optimizer behaves as on 2022. Run `DBCC CHECKDB WITH DATA_PURITY`
   and capture a baseline on the new engine.
4. **Raise the compatibility level to 170 as a separate step**, then compare plans in Query Store. If a query
   regresses, force its 160 plan (`sp_query_store_force_plan`), or set
   `QUERY_OPTIMIZER_COMPATIBILITY_LEVEL = 160` while it's fixed.
5. **Decide the fallback before the upgrade.** A 2025 backup can't be restored on 2022, so going back means the 2022
   backup plus a plan for the writes made since.

### Consequences
- Pro: the engine upgrade and the optimizer change happen in separate steps, so a problem can be traced to one or
  the other.
- Pro: Query Store gives before-and-after evidence for each query.
- Con: **there is no downgrade.** Once restored on 2025 the database can't go back to 2022 (3169), and any writes on
  2025 must be replayed or exported if you fall back.
- Con: the same applies in an availability group: once a newer-version replica becomes primary, older replicas
  can't take the role back. A rolling upgrade upgrades the secondaries first and fails over last.
- Note: in this run the query kept a single plan from 2022 at 160 through 2025 at 170. Query Store reuses the
  `plan_id` when the shape doesn't change and shows the latest compile's engine version and level; a regression
  would show up as a second plan.

### Proof (what the lab shows)
| Step | Expected result (2026-11-18 run) |
|---|---|
| 07a on sql2022: create, workload, flush, CHECKDB, back up | Version **16.0.4255.1**, level **160**; CHECKDB clean; `lab7-<run>-Upgrade22.bak` |
| 07b on sql1: restore | "Converting database 'Upgrade22' from version **957** to the current version **998**", then each upgrade step |
| After the restore | Version **17.0.5065.9**, still level **160**, Query Store on; CHECKDB with DATA_PURITY clean |
| Workload at 160, raise to **170**, workload again | One plan (plan 4, engine 17.0.5065.9, level 170): **44** executions recorded, **56.4** average logical reads; no regression |
| Back up on 2025 | `lab7-<run>-Upgrade25.bak` |
| 07c on sql2022: restore the 2025 backup | Refused: 3013, caused by **3169** (backup from a newer version) |

The workload runs 20 times in each of the three phases (60 in total), but Query Store recorded 44 executions in
this run.

### Takeaway
Restoring on a newer version upgrades the database, and there is no way back. Keep the old compatibility level
first, compare plans with Query Store, raise the level separately, and keep the pre-upgrade backup as the fallback.
