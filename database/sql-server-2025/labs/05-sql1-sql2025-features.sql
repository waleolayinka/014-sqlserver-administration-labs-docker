-- LAB: 5. SQL Server 2025 - optimized locking (with ADR), the JSON type and index, RegEx, the VECTOR type
-- Each new-syntax step runs in its own TRY/CATCH (as dynamic SQL), so a feature this build gates behind
-- PREVIEW_FEATURES is reported, not fatal.
SET NOCOUNT ON;
USE master;
IF DB_ID('Lab2025') IS NOT NULL BEGIN ALTER DATABASE Lab2025 SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE Lab2025; END;
CREATE DATABASE Lab2025;
GO
USE Lab2025;
SELECT compatibility_level FROM sys.databases WHERE name = 'Lab2025';   -- 170 = SQL Server 2025
CREATE TABLE dbo.bed (id int PRIMARY KEY, ward varchar(10), occupied bit);
INSERT dbo.bed SELECT TOP (5000) ROW_NUMBER() OVER (ORDER BY (SELECT 1)), 'A', 0 FROM sys.all_objects a CROSS JOIN sys.all_objects b;
GO
-- 1. Optimized locking: a transaction holds one lock on its own transaction id (XACT) instead of one per row, and
--    takes row locks only after a row qualifies. It needs Accelerated Database Recovery (ADR).
CREATE OR ALTER PROCEDURE dbo.locks_held_by_update AS
BEGIN
  BEGIN TRAN;
  UPDATE dbo.bed SET occupied = 1 WHERE ward = 'A';                      -- 5,000 rows
  SELECT resource_type, request_mode, COUNT(*) AS locks
  FROM sys.dm_tran_locks WHERE request_session_id = @@SPID AND resource_database_id = DB_ID()
  GROUP BY resource_type, request_mode ORDER BY locks DESC;
  ROLLBACK;
END;
GO
PRINT '1a. without optimized locking: one KEY lock per updated row';
ALTER DATABASE Lab2025 SET OPTIMIZED_LOCKING = OFF;
EXEC dbo.locks_held_by_update;
ALTER DATABASE Lab2025 SET ACCELERATED_DATABASE_RECOVERY = ON WITH ROLLBACK IMMEDIATE;
ALTER DATABASE Lab2025 SET OPTIMIZED_LOCKING = ON WITH ROLLBACK IMMEDIATE;
GO
USE Lab2025;
SELECT is_accelerated_database_recovery_on AS adr, is_optimized_locking_on AS optimized_locking FROM sys.databases WHERE name = 'Lab2025';
PRINT '1b. with ADR + optimized locking: the row locks are gone - a transaction-id (XACT) lock instead';
EXEC dbo.locks_held_by_update;
GO
-- 2. The native JSON type (stored binary, validated on insert) and a JSON index.
PRINT '2. JSON type';
BEGIN TRY
  EXEC (N'CREATE TABLE dbo.encounter (id int PRIMARY KEY, doc JSON NOT NULL);
          INSERT dbo.encounter VALUES (1, N''{"mrn":"MRN-00001","ward":"A","vitals":{"hr":72}}''),
                                      (2, N''{"mrn":"MRN-00002","ward":"B","vitals":{"hr":110}}'');
          SELECT id, JSON_VALUE(doc, ''$.mrn'') AS mrn, JSON_VALUE(doc, ''$.vitals.hr'') AS heart_rate FROM dbo.encounter;');
  BEGIN TRY
    EXEC (N'INSERT dbo.encounter VALUES (3, N''{not json'');');
    PRINT '   UNEXPECTED: invalid JSON accepted';
  END TRY
  BEGIN CATCH PRINT '   invalid JSON refused by the type, as expected: ' + LEFT(ERROR_MESSAGE(), 90); END CATCH;
END TRY
BEGIN CATCH PRINT '   not available here: ' + ERROR_MESSAGE(); END CATCH;
BEGIN TRY
  EXEC (N'CREATE JSON INDEX ix_encounter_doc ON dbo.encounter (doc) FOR (''$.mrn'', ''$.ward'');');
  PRINT '   JSON index created on $.mrn and $.ward';
END TRY
BEGIN CATCH PRINT '   JSON index not available here (may need PREVIEW_FEATURES): ' + LEFT(ERROR_MESSAGE(), 120); END CATCH;
GO
-- 3. Regular expressions in T-SQL (compatibility level 170): validate an identifier format.
PRINT '3. RegEx';
BEGIN TRY
  EXEC (N'SELECT v AS value, CASE WHEN REGEXP_LIKE(v, ''^MRN-[0-9]{5}$'') THEN ''valid'' ELSE ''invalid'' END AS mrn_format
          FROM (VALUES (''MRN-00001''), (''MRN-1''), (''mrn-00002'')) t(v);');
END TRY
BEGIN CATCH PRINT '   not available here: ' + ERROR_MESSAGE(); END CATCH;
GO
-- 4. The VECTOR type and a distance - the building block of semantic search over (for example) clinical notes.
--    In healthcare, embeddings of patient text are PHI too: same encryption, access control and audit as the source.
PRINT '4. VECTOR';
BEGIN TRY
  EXEC (N'CREATE TABLE dbo.note_embedding (id int PRIMARY KEY, label varchar(30), emb VECTOR(3));
          INSERT dbo.note_embedding VALUES (1, ''chest pain'', ''[0.9, 0.1, 0.0]''), (2, ''angina'', ''[0.85, 0.15, 0.05]''),
                                           (3, ''sprained ankle'', ''[0.0, 0.2, 0.95]'');
          DECLARE @q VECTOR(3) = ''[0.88, 0.12, 0.02]'';
          SELECT TOP (3) label, VECTOR_DISTANCE(''cosine'', emb, @q) AS cosine_distance FROM dbo.note_embedding ORDER BY cosine_distance;');
END TRY
BEGIN CATCH PRINT '   not available here: ' + ERROR_MESSAGE(); END CATCH;
GO
