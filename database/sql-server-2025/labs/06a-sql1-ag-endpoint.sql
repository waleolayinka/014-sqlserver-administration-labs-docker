-- LAB: 6. Read-scale availability group (CLUSTER_TYPE = NONE) - sql1: clean up, certificate, endpoint
-- No Windows cluster and no domain: the replicas authenticate their mirroring endpoints with certificates, each
-- trusting the other's public certificate. CLUSTER_TYPE = NONE means read scale-out and MANUAL failover only - for
-- automatic failover you need a cluster manager (WSFC on Windows, Pacemaker on Linux).
SET NOCOUNT ON;
USE master;
IF EXISTS (SELECT 1 FROM sys.availability_groups WHERE name = 'ag1') DROP AVAILABILITY GROUP ag1;
-- After a failover this side may hold AGLab as a secondary copy (RESTORING): that is dropped as is; an online one
-- first loses its sessions.
IF EXISTS (SELECT 1 FROM sys.databases WHERE name = 'AGLab' AND state_desc = 'ONLINE')
  ALTER DATABASE AGLab SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
IF DB_ID('AGLab') IS NOT NULL DROP DATABASE AGLab;
IF EXISTS (SELECT 1 FROM sys.endpoints WHERE name = 'Hadr_endpoint') DROP ENDPOINT Hadr_endpoint;
DECLARE @sql nvarchar(max) = N'';
SELECT @sql += N'DROP CERTIFICATE ' + QUOTENAME(name) + N';' FROM sys.certificates WHERE name LIKE 'ag[_]%';
SELECT @sql += N'DROP USER ' + QUOTENAME(name) + N';' FROM sys.database_principals WHERE name LIKE 'ag[_]user[_]%';
SELECT @sql += N'DROP LOGIN ' + QUOTENAME(name) + N';' FROM sys.server_principals WHERE name LIKE 'ag[_]login[_]%';
EXEC (@sql);
IF NOT EXISTS (SELECT 1 FROM sys.symmetric_keys WHERE name = '##MS_DatabaseMasterKey##')
  CREATE MASTER KEY ENCRYPTION BY PASSWORD = 'MasterKey!Lab-sql1';
CREATE CERTIFICATE ag_sql1_$(RUN) WITH SUBJECT = 'AG endpoint sql1';
BACKUP CERTIFICATE ag_sql1_$(RUN) TO FILE = '/var/opt/mssql/backup/lab6-$(RUN)-sql1.cer';   -- public part only
CREATE ENDPOINT Hadr_endpoint STATE = STARTED AS TCP (LISTENER_PORT = 5022)
  FOR DATABASE_MIRRORING (ROLE = ALL, AUTHENTICATION = CERTIFICATE ag_sql1_$(RUN), ENCRYPTION = REQUIRED ALGORITHM AES);
PRINT '1. sql1: certificate ag_sql1_$(RUN), its public part shared, endpoint on 5022 (certificate auth, AES)';
