-- LAB: 4. CDC - capture changes, read them, and see why a stopped capture job makes the transaction log grow
-- CDC = two SQL Agent jobs: capture (reads the log into cdc.<table>_CT) and cleanup (deletes changes older than the
-- retention, 3 days by default). Log records can't be reused until capture has read them - so if capture stops, the
-- log keeps growing (log_reuse_wait_desc = REPLICATION). AWS DMS reads SQL Server changes the same way.
SET NOCOUNT ON;
USE master;
IF DB_ID('CdcLab') IS NOT NULL BEGIN ALTER DATABASE CdcLab SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE CdcLab; END;
CREATE DATABASE CdcLab;
ALTER DATABASE CdcLab SET RECOVERY SIMPLE;   -- even in SIMPLE, CDC holds the log until it is captured
GO
USE CdcLab;
EXEC sys.sp_cdc_enable_db;
CREATE TABLE dbo.appointment (id int PRIMARY KEY, patient nvarchar(40), status varchar(20));
EXEC sys.sp_cdc_enable_table @source_schema = 'dbo', @source_name = 'appointment', @role_name = NULL, @supports_net_changes = 1;
PRINT '1. CDC enabled on the database and dbo.appointment; its two Agent jobs:';
SELECT job_type, maxtrans, maxscans, pollinginterval, retention AS retention_minutes FROM msdb.dbo.cdc_jobs WHERE database_id = DB_ID();

INSERT dbo.appointment VALUES (1, N'Ada Obi', 'booked'), (2, N'Ben Cole', 'booked');
UPDATE dbo.appointment SET status = 'checked-in' WHERE id = 1;
DELETE dbo.appointment WHERE id = 2;
WAITFOR DELAY '00:00:12';   -- the capture job polls every 5 s
PRINT '2. the changes, as CDC captured them (operation: 1 delete, 2 insert, 3 before update, 4 after update):';
SELECT __$operation AS op, id, patient, status
FROM cdc.fn_cdc_get_all_changes_dbo_appointment(sys.fn_cdc_get_min_lsn('dbo_appointment'), sys.fn_cdc_get_max_lsn(), N'all update old')
ORDER BY __$start_lsn, __$seqval, __$operation;
GO
-- 3. Stop the capture job and keep writing: the log can't be reused.
EXEC sys.sp_cdc_stop_job @job_type = N'capture';
WAITFOR DELAY '00:00:03';
DECLARE @i int = 0;
WHILE @i < 20000 BEGIN
  INSERT dbo.appointment VALUES (1000 + @i, N'load', 'booked');
  SET @i += 1;
END;
CHECKPOINT;
PRINT '3. capture STOPPED, 20,000 writes, CHECKPOINT - the log is held:';
SELECT d.log_reuse_wait_desc, CAST(u.used_log_space_in_bytes / 1048576.0 AS decimal(9, 1)) AS log_used_mb,
       CAST(u.used_log_space_in_percent AS decimal(5, 1)) AS log_used_pct
FROM sys.databases d CROSS JOIN sys.dm_db_log_space_usage u WHERE d.database_id = DB_ID();
GO
-- 4. Start it again: once it has caught up, a checkpoint frees the log.
EXEC sys.sp_cdc_start_job @job_type = N'capture';
WAITFOR DELAY '00:00:20';
CHECKPOINT;
PRINT '4. capture STARTED again and caught up, CHECKPOINT - the log is free to reuse:';
SELECT d.log_reuse_wait_desc, CAST(u.used_log_space_in_bytes / 1048576.0 AS decimal(9, 1)) AS log_used_mb,
       CAST(u.used_log_space_in_percent AS decimal(5, 1)) AS log_used_pct
FROM sys.databases d CROSS JOIN sys.dm_db_log_space_usage u WHERE d.database_id = DB_ID();
SELECT COUNT(*) AS captured_changes FROM cdc.dbo_appointment_CT;
-- Production checks: sys.dm_cdc_log_scan_sessions (latency, errors), sys.dm_cdc_errors, log_reuse_wait_desc, and an
-- alert when the capture job isn't running. A change feed that stops silently is the classic CDC incident.
