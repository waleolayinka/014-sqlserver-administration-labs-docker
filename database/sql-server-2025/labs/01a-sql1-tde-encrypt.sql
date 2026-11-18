-- LAB: 1. TDE - encrypt a database, back up the certificate AND its private key, back up the database
-- Key chain: database master key (in master) -> certificate (in master) -> database encryption key (in the database).
-- The classic mistake: backing up the database but not the certificate with its private key - then no other
-- server can restore it (lab 01b proves it).
SET NOCOUNT ON;
USE master;
IF DB_ID('PatientsTDE') IS NOT NULL BEGIN ALTER DATABASE PatientsTDE SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE PatientsTDE; END;
-- Never DROP a certificate that ever protected an encryption key: tempdb's key and old backups may still need it
-- (dev lab, 2026-11-18: dropping and recreating TDE_Cert made the next BACKUP fail with 33111). So each run makes
-- its own certificate, TDE_Cert_<run id>, and keeps the old ones.
IF NOT EXISTS (SELECT 1 FROM sys.symmetric_keys WHERE name = '##MS_DatabaseMasterKey##')
  CREATE MASTER KEY ENCRYPTION BY PASSWORD = 'MasterKey!Lab-sql1';
CREATE CERTIFICATE TDE_Cert_$(RUN) WITH SUBJECT = 'TDE lab certificate $(RUN)';
PRINT '1. master key and certificate TDE_Cert_$(RUN) created in master';

CREATE DATABASE PatientsTDE;
GO
USE PatientsTDE;
CREATE TABLE dbo.patient (id int PRIMARY KEY, name nvarchar(50), mrn varchar(12));
INSERT dbo.patient VALUES (1, N'Ada Obi', 'MRN-00001'), (2, N'Ben Cole', 'MRN-00002'), (3, N'Chi Eze', 'MRN-00003');
CREATE DATABASE ENCRYPTION KEY WITH ALGORITHM = AES_256 ENCRYPTION BY SERVER CERTIFICATE TDE_Cert_$(RUN);
GO
USE master;
ALTER DATABASE PatientsTDE SET ENCRYPTION ON;
WHILE (SELECT encryption_state FROM sys.dm_database_encryption_keys WHERE database_id = DB_ID('PatientsTDE')) <> 3
  WAITFOR DELAY '00:00:01';
SELECT DB_NAME(database_id) AS db, encryption_state_desc, key_algorithm, key_length
FROM sys.dm_database_encryption_keys;   -- tempdb is encrypted too, as soon as any database uses TDE
PRINT '2. PatientsTDE encrypted (and tempdb with it)';

-- The certificate WITH its private key, protected by a password: store these apart from the backups.
BACKUP CERTIFICATE TDE_Cert_$(RUN) TO FILE = '/var/opt/mssql/backup/lab1-$(RUN)-TDE_Cert.cer'
  WITH PRIVATE KEY (FILE = '/var/opt/mssql/backup/lab1-$(RUN)-TDE_Cert.pvk', ENCRYPTION BY PASSWORD = 'CertBackup!Lab1');
BACKUP DATABASE PatientsTDE TO DISK = '/var/opt/mssql/backup/lab1-$(RUN)-PatientsTDE.bak' WITH INIT, COMPRESSION, CHECKSUM;
PRINT '3. certificate + private key and the database backed up to the shared backup volume';
