-- LAB: 6. Read-scale availability group - sql2: join, let automatic seeding copy the database, read it
SET NOCOUNT ON;
USE master;
ALTER AVAILABILITY GROUP ag1 JOIN WITH (CLUSTER_TYPE = NONE);
ALTER AVAILABILITY GROUP ag1 GRANT CREATE ANY DATABASE;          -- lets automatic seeding create AGLab here
DECLARE @i int = 0;
WHILE @i < 60 AND NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = 'AGLab' AND state_desc = 'ONLINE')
BEGIN WAITFOR DELAY '00:00:01'; SET @i += 1; END;
WAITFOR DELAY '00:00:03';
PRINT '4. sql2: joined; AGLab seeded automatically in about ' + CAST(@i AS varchar) + ' s';
SELECT 'sql2 (secondary)' AS replica, COUNT(*) AS admissions FROM AGLab.dbo.admission;
BEGIN TRY
  INSERT AGLab.dbo.admission (ward) VALUES ('X');
  PRINT '   UNEXPECTED: wrote to a secondary';
END TRY
BEGIN CATCH PRINT '   a write on the secondary is refused, as expected: ' + LEFT(ERROR_MESSAGE(), 100); END CATCH;
