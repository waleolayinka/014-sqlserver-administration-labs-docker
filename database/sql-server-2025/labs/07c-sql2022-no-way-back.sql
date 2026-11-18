-- LAB: 7. Upgrade 2022 -> 2025 - on sql2022: a 2025 backup can't be restored on 2022 (no downgrade path)
-- The same holds in an availability group: once a replica on the newer version is primary, the older replicas
-- can't take the role back - which is why a rolling upgrade does the secondaries first and fails over last.
SET NOCOUNT ON;
USE master;
PRINT '1. restore the 2025 backup on SQL Server 2022:';
BEGIN TRY
  RESTORE DATABASE Upgrade25_on_2022 FROM DISK = '/var/opt/mssql/backup/lab7-$(RUN)-Upgrade25.bak'
    WITH MOVE 'Upgrade22' TO '/var/opt/mssql/data/Upgrade25_on_2022.mdf',
         MOVE 'Upgrade22_log' TO '/var/opt/mssql/data/Upgrade25_on_2022_log.ldf', REPLACE;
  PRINT '   UNEXPECTED: it restored';
END TRY
BEGIN CATCH
  -- CATCH sees the last error (3013); the cause before it is 3169: the backup was taken on a newer version.
  PRINT '   refused, as expected - error ' + CAST(ERROR_NUMBER() AS varchar) + ': ' + ERROR_MESSAGE()
      + ' (cause: 3169, the backup comes from a newer version)';
END CATCH;
PRINT '2. so the fallback plan for an upgrade is decided BEFORE it: keep the 2022 backup (and plan for the writes since)';
