-- LAB: 7. Upgrade 2022 -> 2025 - on sql2022: a database with a workload in Query Store, checked, backed up
-- The upgrade path: back up on the old version, restore on the new one (the restore upgrades the database), keep
-- the OLD compatibility level, capture a baseline, then raise it and compare plans. Query Store travels with the
-- database, so the 2022 plans are the "before" picture on 2025.
SET NOCOUNT ON;
USE master;
IF DB_ID('Upgrade22') IS NOT NULL BEGIN ALTER DATABASE Upgrade22 SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE Upgrade22; END;
CREATE DATABASE Upgrade22;
ALTER DATABASE Upgrade22 SET QUERY_STORE = ON (OPERATION_MODE = READ_WRITE, QUERY_CAPTURE_MODE = ALL);
GO
USE Upgrade22;
CREATE TABLE dbo.claim (id int IDENTITY PRIMARY KEY, payer_id int NOT NULL, status varchar(10) NOT NULL, amount money NOT NULL);
INSERT dbo.claim (payer_id, status, amount)
  SELECT TOP (50000) ABS(CHECKSUM(NEWID())) % 200, CASE WHEN ABS(CHECKSUM(NEWID())) % 10 = 0 THEN 'denied' ELSE 'paid' END, 100
  FROM sys.all_objects a CROSS JOIN sys.all_objects b;
CREATE INDEX ix_claim_payer ON dbo.claim (payer_id) INCLUDE (status);
GO
CREATE OR ALTER PROCEDURE dbo.denied_by_payer @payer int AS
  DECLARE @denied int, @amount money;     -- into variables: the workload returns no result sets
  SELECT @denied = COUNT(*), @amount = SUM(amount) FROM dbo.claim WHERE payer_id = @payer AND status = 'denied';
GO
DECLARE @i int = 0;
WHILE @i < 20 BEGIN EXEC dbo.denied_by_payer @payer = @i; SET @i += 1; END;
GO
SELECT CAST(SERVERPROPERTY('ProductVersion') AS varchar(20)) AS version, compatibility_level
FROM sys.databases WHERE name = 'Upgrade22';
PRINT '1. sql2022: Upgrade22 at compatibility level 160, a workload captured by Query Store';
-- Query Store keeps recent runtime statistics in memory and writes them every 15 minutes: flush, or the backup
-- carries the plans without their numbers (lab note, 2026-11-18: the 2022 baseline arrived with no executions).
EXEC Upgrade22.sys.sp_query_store_flush_db;
DBCC CHECKDB (Upgrade22) WITH NO_INFOMSGS;            -- never upgrade a database you haven't checked
PRINT '2. DBCC CHECKDB clean';
BACKUP DATABASE Upgrade22 TO DISK = '/var/opt/mssql/backup/lab7-$(RUN)-Upgrade22.bak' WITH INIT, CHECKSUM;
PRINT '3. backed up for the restore on SQL Server 2025 (sql1)';
