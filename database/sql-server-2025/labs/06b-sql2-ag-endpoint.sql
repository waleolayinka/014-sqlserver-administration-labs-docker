-- LAB: 6. Read-scale availability group - sql2: clean up, its own certificate and endpoint; trust sql1's certificate
SET NOCOUNT ON;
USE master;
IF EXISTS (SELECT 1 FROM sys.availability_groups WHERE name = 'ag1') DROP AVAILABILITY GROUP ag1;
IF EXISTS (SELECT 1 FROM sys.databases WHERE name = 'AGLab' AND state_desc = 'ONLINE')
  ALTER DATABASE AGLab SET SINGLE_USER WITH ROLLBACK IMMEDIATE;   -- it may be the primary after a failover
IF DB_ID('AGLab') IS NOT NULL DROP DATABASE AGLab;
IF EXISTS (SELECT 1 FROM sys.endpoints WHERE name = 'Hadr_endpoint') DROP ENDPOINT Hadr_endpoint;
DECLARE @sql nvarchar(max) = N'';
SELECT @sql += N'DROP CERTIFICATE ' + QUOTENAME(name) + N';' FROM sys.certificates WHERE name LIKE 'ag[_]%';
SELECT @sql += N'DROP USER ' + QUOTENAME(name) + N';' FROM sys.database_principals WHERE name LIKE 'ag[_]user[_]%';
SELECT @sql += N'DROP LOGIN ' + QUOTENAME(name) + N';' FROM sys.server_principals WHERE name LIKE 'ag[_]login[_]%';
EXEC (@sql);
IF NOT EXISTS (SELECT 1 FROM sys.symmetric_keys WHERE name = '##MS_DatabaseMasterKey##')
  CREATE MASTER KEY ENCRYPTION BY PASSWORD = 'MasterKey!Lab-sql2';
CREATE CERTIFICATE ag_sql2_$(RUN) WITH SUBJECT = 'AG endpoint sql2';
BACKUP CERTIFICATE ag_sql2_$(RUN) TO FILE = '/var/opt/mssql/backup/lab6-$(RUN)-sql2.cer';
CREATE ENDPOINT Hadr_endpoint STATE = STARTED AS TCP (LISTENER_PORT = 5022)
  FOR DATABASE_MIRRORING (ROLE = ALL, AUTHENTICATION = CERTIFICATE ag_sql2_$(RUN), ENCRYPTION = REQUIRED ALGORITHM AES);
-- sql1 connects as a login mapped to its certificate: no password ever crosses between the replicas.
CREATE LOGIN ag_login_sql1 WITH PASSWORD = 'NotUsed!ForCertAuth1';
CREATE USER ag_user_sql1 FOR LOGIN ag_login_sql1;
CREATE CERTIFICATE ag_sql1_pub_$(RUN) AUTHORIZATION ag_user_sql1 FROM FILE = '/var/opt/mssql/backup/lab6-$(RUN)-sql1.cer';
GRANT CONNECT ON ENDPOINT::Hadr_endpoint TO ag_login_sql1;
PRINT '2. sql2: its own certificate and endpoint; trusts sql1 (a login mapped to sql1''s public certificate)';
