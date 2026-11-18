# Architecture Decision Records - SQL Server labs

One record per lab: the problem it addresses, the decision a DBA makes, what that decision costs, and how the lab
proves it. Read the lab's `.sql` file alongside its record; the file comments explain each step.

| ADR | Lab | Status | Run with |
|---|---|---|---|
| [ADR-001](#adr-001-encrypt-data-at-rest-with-tde-and-back-up-the-certificate-separately) | 1. TDE | Done | `make lab N=1` |
| [ADR-002](#adr-002-full-recovery-model-with-a-full--differential--log-backup-chain) | 2. Backup chain + PITR | Done | `make lab N=2` |
| [ADR-003](#adr-003-query-store) | 3. Query Store | Not started | `make lab N=3` |
| [ADR-004](#adr-004-change-data-capture) | 4. CDC | Not started | `make lab N=4` |
| [ADR-005](#adr-005-sql-server-2025-features) | 5. SQL Server 2025 | Not started | `make lab N=5` |
| [ADR-006](#adr-006-read-scale-availability-group) | 6. Availability group | Not started | `make lab N=6` |
| [ADR-007](#adr-007-upgrade-2022--2025) | 7. Upgrade 2022 -> 2025 | Not started | `make up22`, then `make lab N=7` |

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

- **Lab:** 3 - [03-sql1-query-store-sniffing.sql](../database/sql-server-2025/labs/03-sql1-query-store-sniffing.sql)
- **Status:** Not started

### Context
### Decision
### Consequences
### Proof (what the lab shows)
### Takeaway

---

## ADR-004: Change Data Capture

- **Lab:** 4 - [04-sql1-cdc.sql](../database/sql-server-2025/labs/04-sql1-cdc.sql)
- **Status:** Not started

### Context
### Decision
### Consequences
### Proof (what the lab shows)
### Takeaway

---

## ADR-005: SQL Server 2025 features

- **Lab:** 5 - [05-sql1-sql2025-features.sql](../database/sql-server-2025/labs/05-sql1-sql2025-features.sql)
- **Status:** Not started

### Context
### Decision
### Consequences
### Proof (what the lab shows)
### Takeaway

---

## ADR-006: Read-scale availability group

- **Lab:** 6 - [06a](../database/sql-server-2025/labs/06a-sql1-ag-endpoint.sql) through
  [06k](../database/sql-server-2025/labs/06k-sql1-read-after-failover.sql) (sql1 and sql2)
- **Status:** Not started

### Context
### Decision
### Consequences
### Proof (what the lab shows)
### Takeaway

---

## ADR-007: Upgrade 2022 -> 2025

- **Lab:** 7 - [07a](../database/sql-server-2025/labs/07a-sql2022-baseline-backup.sql) (sql2022),
  [07b](../database/sql-server-2025/labs/07b-sql1-restore-upgrade.sql) (sql1),
  [07c](../database/sql-server-2025/labs/07c-sql2022-no-way-back.sql) (sql2022)
- **Status:** Not started

### Context
### Decision
### Consequences
### Proof (what the lab shows)
### Takeaway
