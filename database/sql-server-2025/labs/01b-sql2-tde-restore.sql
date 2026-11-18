-- LAB: 1. TDE - restore on another server: first without the certificate (fails), then with it (works)
SET NOCOUNT ON;
USE master;
IF DB_ID('PatientsTDE') IS NOT NULL BEGIN ALTER DATABASE PatientsTDE SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE PatientsTDE; END;

PRINT '1. restore on sql2 WITHOUT the certificate:';
BEGIN TRY
  RESTORE DATABASE PatientsTDE FROM DISK = '/var/opt/mssql/backup/lab1-$(RUN)-PatientsTDE.bak' WITH REPLACE;
  PRINT '   UNEXPECTED: it restored';
END TRY
BEGIN CATCH
  -- CATCH sees only the last error (3013); the one before it is the reason: 33111 "Cannot find server certificate
  -- with thumbprint ..." - this server has no copy of this run's certificate.
  PRINT '   refused, as expected - error ' + CAST(ERROR_NUMBER() AS varchar) + ': ' + ERROR_MESSAGE()
      + ' (cause: 33111, no server certificate with the thumbprint the backup needs)';
END CATCH;
GO
USE master;
IF NOT EXISTS (SELECT 1 FROM sys.symmetric_keys WHERE name = '##MS_DatabaseMasterKey##')
  CREATE MASTER KEY ENCRYPTION BY PASSWORD = 'MasterKey!Lab-sql2';   -- sql2's own master key, a different password
CREATE CERTIFICATE TDE_Cert_$(RUN) FROM FILE = '/var/opt/mssql/backup/lab1-$(RUN)-TDE_Cert.cer'
  WITH PRIVATE KEY (FILE = '/var/opt/mssql/backup/lab1-$(RUN)-TDE_Cert.pvk', DECRYPTION BY PASSWORD = 'CertBackup!Lab1');
PRINT '2. certificate restored on sql2 from the .cer + .pvk backup';
RESTORE DATABASE PatientsTDE FROM DISK = '/var/opt/mssql/backup/lab1-$(RUN)-PatientsTDE.bak' WITH REPLACE, CHECKSUM;
GO
SELECT 'sql2' AS server, id, name, mrn FROM PatientsTDE.dbo.patient;
PRINT '3. restored and readable on sql2 - only because the certificate travelled with it';
