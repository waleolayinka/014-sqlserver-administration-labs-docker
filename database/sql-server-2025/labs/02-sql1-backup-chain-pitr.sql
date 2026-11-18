-- LAB: 2. Backup chain - full, differential, log; then restore to the moment before a mistake (STOPAT)
-- Point-in-time restore needs the FULL recovery model and an unbroken chain of log backups. Restore order:
-- full (NORECOVERY) -> latest differential (NORECOVERY) -> every log after it, the last one with STOPAT + RECOVERY.
SET NOCOUNT ON;
USE master;
IF DB_ID('Clinic') IS NOT NULL BEGIN ALTER DATABASE Clinic SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE Clinic; END;
IF DB_ID('Clinic_PITR') IS NOT NULL DROP DATABASE Clinic_PITR;
CREATE DATABASE Clinic;
ALTER DATABASE Clinic SET RECOVERY FULL;
GO
DECLARE @stopat datetime2;
USE Clinic;
CREATE TABLE dbo.visit (id int IDENTITY PRIMARY KEY, note nvarchar(40), at datetime2 DEFAULT SYSDATETIME());
INSERT dbo.visit (note) VALUES (N'before full'), (N'before full'), (N'before full');
BACKUP DATABASE Clinic TO DISK = '/var/opt/mssql/backup/lab2-full.bak' WITH INIT, CHECKSUM;
INSERT dbo.visit (note) VALUES (N'after full'), (N'after full'), (N'after full');
BACKUP DATABASE Clinic TO DISK = '/var/opt/mssql/backup/lab2-diff.bak' WITH DIFFERENTIAL, INIT, CHECKSUM;
INSERT dbo.visit (note) VALUES (N'after diff'), (N'after diff'), (N'after diff');
BACKUP LOG Clinic TO DISK = '/var/opt/mssql/backup/lab2-log1.trn' WITH INIT, CHECKSUM;
INSERT dbo.visit (note) VALUES (N'just before the mistake'), (N'just before the mistake');
WAITFOR DELAY '00:00:02';
SET @stopat = SYSDATETIME();                 -- STOPAT is in the server's local time
WAITFOR DELAY '00:00:02';
DELETE FROM dbo.visit;                       -- the mistake: no WHERE
BACKUP LOG Clinic TO DISK = '/var/opt/mssql/backup/lab2-log2.trn' WITH INIT, CHECKSUM;
PRINT '1. chain taken: full, diff, log1; 11 rows; then everything deleted at ' + CONVERT(varchar, DATEADD(SECOND, 2, @stopat), 121) + '; log2';

USE master;
RESTORE VERIFYONLY FROM DISK = '/var/opt/mssql/backup/lab2-full.bak' WITH CHECKSUM;
RESTORE DATABASE Clinic_PITR FROM DISK = '/var/opt/mssql/backup/lab2-full.bak'
  WITH MOVE 'Clinic' TO '/var/opt/mssql/data/Clinic_PITR.mdf', MOVE 'Clinic_log' TO '/var/opt/mssql/data/Clinic_PITR_log.ldf',
       NORECOVERY, REPLACE;
RESTORE DATABASE Clinic_PITR FROM DISK = '/var/opt/mssql/backup/lab2-diff.bak' WITH NORECOVERY;
RESTORE LOG Clinic_PITR FROM DISK = '/var/opt/mssql/backup/lab2-log1.trn' WITH NORECOVERY;
RESTORE LOG Clinic_PITR FROM DISK = '/var/opt/mssql/backup/lab2-log2.trn' WITH STOPAT = @stopat, RECOVERY;
PRINT '2. restored as Clinic_PITR: full -> diff -> log1 -> log2 STOPAT ' + CONVERT(varchar, @stopat, 121);

SELECT 'Clinic (after the mistake)' AS db, COUNT(*) AS rows FROM Clinic.dbo.visit
UNION ALL SELECT 'Clinic_PITR (just before it)', COUNT(*) FROM Clinic_PITR.dbo.visit;
SELECT note, COUNT(*) AS rows FROM Clinic_PITR.dbo.visit GROUP BY note ORDER BY MIN(id);
-- msdb keeps the history a DBA checks before a restore: which backups exist, their LSNs, whether they're damaged.
SELECT database_name, type AS kind /* D full, I diff, L log */, backup_finish_date, first_lsn, last_lsn, has_backup_checksums
FROM msdb.dbo.backupset WHERE database_name = 'Clinic' ORDER BY backup_finish_date;
