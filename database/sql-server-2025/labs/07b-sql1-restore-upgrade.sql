-- LAB: 7. Upgrade 2022 -> 2025 - on sql1: restore (the database upgrades), baseline at 160, then raise to 170
SET NOCOUNT ON;
USE master;
IF DB_ID('Upgrade22') IS NOT NULL BEGIN ALTER DATABASE Upgrade22 SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE Upgrade22; END;
-- The restore upgrades the database's internal version - watch the "upgrade step" messages. From here on it can't
-- be restored on 2022 again (lab 07c proves it): the fallback is the 2022 backup, plus anything written since.
RESTORE DATABASE Upgrade22 FROM DISK = '/var/opt/mssql/backup/lab7-$(RUN)-Upgrade22.bak' WITH REPLACE, CHECKSUM;
GO
SELECT CAST(SERVERPROPERTY('ProductVersion') AS varchar(20)) AS version, compatibility_level, is_query_store_on
FROM sys.databases WHERE name = 'Upgrade22';
PRINT '1. sql1 (2025): restored and upgraded - still at compatibility level 160, so the optimizer behaves as on 2022';
DBCC CHECKDB (Upgrade22) WITH NO_INFOMSGS, DATA_PURITY;
PRINT '2. DBCC CHECKDB clean after the upgrade';
GO
-- 3. A baseline on the new engine at the old level (160), then the new level (170) - each in its own batch.
USE Upgrade22;
DECLARE @i int = 0;
WHILE @i < 20 BEGIN EXEC dbo.denied_by_payer @payer = @i; SET @i += 1; END;
GO
ALTER DATABASE Upgrade22 SET COMPATIBILITY_LEVEL = 170;
GO
USE Upgrade22;
DECLARE @i int = 0;
WHILE @i < 20 BEGIN EXEC dbo.denied_by_payer @payer = @i; SET @i += 1; END;
EXEC sys.sp_query_store_flush_db;
GO
-- One plan here means its shape didn't change from 2022 to 2025 or from 160 to 170: Query Store keeps the same plan_id
-- (its engine_version and compatibility_level show the latest compile). A regression shows as a second plan.
PRINT '3. the query''s plans from Query Store, across 2022 (160), 2025 (160) and 2025 (170) - one row per distinct plan:';
SELECT p.plan_id, p.engine_version, p.compatibility_level, SUM(rs.count_executions) AS executions,
       CAST(SUM(rs.avg_logical_io_reads * rs.count_executions) / NULLIF(SUM(rs.count_executions), 0) AS decimal(10, 1)) AS avg_logical_reads
FROM sys.query_store_query_text t
JOIN sys.query_store_query q ON q.query_text_id = t.query_text_id
JOIN sys.query_store_plan p ON p.query_id = q.query_id
JOIN sys.query_store_runtime_stats rs ON rs.plan_id = p.plan_id
WHERE t.query_sql_text LIKE '%FROM dbo.claim WHERE payer_id = @payer%' AND t.query_sql_text NOT LIKE '%query_store%'
GROUP BY p.plan_id, p.engine_version, p.compatibility_level ORDER BY p.plan_id;
-- In a real upgrade: compare these for the top queries; a plan that got worse at 170 is forced back to its 160 plan
-- (sp_query_store_force_plan), or the database set to QUERY_OPTIMIZER_COMPATIBILITY_LEVEL = 160 while it's fixed.
BACKUP DATABASE Upgrade22 TO DISK = '/var/opt/mssql/backup/lab7-$(RUN)-Upgrade25.bak' WITH INIT, CHECKSUM;
PRINT '4. backed up on 2025 - for the "no way back" test on sql2022';
