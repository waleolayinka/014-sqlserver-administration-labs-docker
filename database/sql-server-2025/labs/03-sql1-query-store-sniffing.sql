-- LAB: 3. Query Store - a parameter-sniffing regression, found and fixed by forcing the good plan
-- One clinic owns almost every order; a hundred others have one each. A procedure compiled for a small clinic gets a
-- seek + key lookup plan - great for 1 row, terrible for 100,000. Query Store keeps every plan with its runtime
-- stats, so the regression is visible and the good plan can be forced without touching code.
SET NOCOUNT ON;
USE master;
IF DB_ID('QSLab') IS NOT NULL BEGIN ALTER DATABASE QSLab SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE QSLab; END;
CREATE DATABASE QSLab;
ALTER DATABASE QSLab SET QUERY_STORE = ON (OPERATION_MODE = READ_WRITE, QUERY_CAPTURE_MODE = ALL, INTERVAL_LENGTH_MINUTES = 1);
GO
USE QSLab;
-- 2022+ would fix this kind of skew by itself (parameter-sensitive plans) - off here, to see the classic problem.
ALTER DATABASE SCOPED CONFIGURATION SET PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = OFF;
CREATE TABLE dbo.orders (id int IDENTITY PRIMARY KEY, clinic_id int NOT NULL, amount money NOT NULL, filler char(200) NOT NULL DEFAULT 'x');
INSERT dbo.orders (clinic_id, amount)
  SELECT TOP (100000) 1, 10 FROM sys.all_objects a CROSS JOIN sys.all_objects b;       -- clinic 1: 100,000 orders
INSERT dbo.orders (clinic_id, amount)
  SELECT TOP (100) 1 + ROW_NUMBER() OVER (ORDER BY (SELECT 1)), 20 FROM sys.all_objects; -- clinics 2..101: one each
CREATE INDEX ix_orders_clinic ON dbo.orders (clinic_id);
UPDATE STATISTICS dbo.orders WITH FULLSCAN;
GO
CREATE OR ALTER PROCEDURE dbo.orders_by_clinic @clinic int AS
  SELECT COUNT(*) AS orders, SUM(amount) AS total FROM dbo.orders WHERE clinic_id = @clinic;
GO
-- 1. Compiled first for a small clinic: the cached plan is seek + lookup. Then the big clinic reuses it.
EXEC dbo.orders_by_clinic @clinic = 2;
EXEC dbo.orders_by_clinic @clinic = 1; EXEC dbo.orders_by_clinic @clinic = 1; EXEC dbo.orders_by_clinic @clinic = 1;
-- 2. Recompiled for the big clinic: a scan plan, far fewer reads for clinic 1.
EXEC sp_recompile 'dbo.orders_by_clinic';
EXEC dbo.orders_by_clinic @clinic = 1; EXEC dbo.orders_by_clinic @clinic = 1; EXEC dbo.orders_by_clinic @clinic = 1;
GO
PRINT '1. Query Store: one query, two plans - compare the reads (the regression a DBA looks for)';
SELECT p.plan_id, p.is_forced_plan, SUM(rs.count_executions) AS executions, CAST(AVG(rs.avg_logical_io_reads) AS bigint) AS avg_logical_reads,
       CASE WHEN CAST(p.query_plan AS nvarchar(max)) LIKE '%Key Lookup%' OR CAST(p.query_plan AS nvarchar(max)) LIKE '%Lookup="1"%' THEN 'seek + lookup' ELSE 'scan' END AS shape
FROM sys.query_store_query q
JOIN sys.query_store_plan p ON p.query_id = q.query_id
JOIN sys.query_store_runtime_stats rs ON rs.plan_id = p.plan_id
WHERE q.object_id = OBJECT_ID('dbo.orders_by_clinic')
GROUP BY p.plan_id, p.is_forced_plan, CAST(p.query_plan AS nvarchar(max))
ORDER BY p.plan_id;

-- 3. Force the plan with the fewest reads per execution for the big clinic (here: the scan) - no code change.
DECLARE @query_id bigint, @plan_id bigint;
SELECT TOP (1) @query_id = q.query_id, @plan_id = p.plan_id
FROM sys.query_store_query q
JOIN sys.query_store_plan p ON p.query_id = q.query_id
WHERE q.object_id = OBJECT_ID('dbo.orders_by_clinic')
  AND CAST(p.query_plan AS nvarchar(max)) NOT LIKE '%Lookup="1"%'
ORDER BY p.plan_id DESC;
EXEC sp_query_store_force_plan @query_id = @query_id, @plan_id = @plan_id;
PRINT '2. forced plan ' + CAST(@plan_id AS varchar) + ' for query ' + CAST(@query_id AS varchar);

-- 4. Even compiled for a small clinic again, the forced plan is used.
EXEC sp_recompile 'dbo.orders_by_clinic';
EXEC dbo.orders_by_clinic @clinic = 2;
EXEC dbo.orders_by_clinic @clinic = 1;
GO
PRINT '3. after recompiling for clinic 2 again: the forced plan keeps being used';
SELECT p.plan_id, p.is_forced_plan, p.force_failure_count, p.last_execution_time
FROM sys.query_store_plan p JOIN sys.query_store_query q ON q.query_id = p.query_id
WHERE q.object_id = OBJECT_ID('dbo.orders_by_clinic') ORDER BY p.plan_id;
-- In the real world: find regressions in SSMS (Query Store > Regressed Queries) or sys.query_store_* as above; force
-- the good plan now, then fix the cause (statistics, an index that covers amount, OPTIMIZE FOR, PSP optimization).
