-- LAB: 6. Read-scale availability group - sql1: trust sql2's certificate, create the database and the AG
SET NOCOUNT ON;
USE master;
CREATE LOGIN ag_login_sql2 WITH PASSWORD = 'NotUsed!ForCertAuth2';
CREATE USER ag_user_sql2 FOR LOGIN ag_login_sql2;
CREATE CERTIFICATE ag_sql2_pub_$(RUN) AUTHORIZATION ag_user_sql2 FROM FILE = '/var/opt/mssql/backup/lab6-$(RUN)-sql2.cer';
GRANT CONNECT ON ENDPOINT::Hadr_endpoint TO ag_login_sql2;
CREATE DATABASE AGLab;
ALTER DATABASE AGLab SET RECOVERY FULL;                          -- an AG database must be FULL, with a full backup
GO
CREATE TABLE AGLab.dbo.admission (id int IDENTITY PRIMARY KEY, ward varchar(20), at datetime2 DEFAULT SYSDATETIME());
INSERT AGLab.dbo.admission (ward) VALUES ('A'), ('B'), ('C');
BACKUP DATABASE AGLab TO DISK = '/var/opt/mssql/backup/lab6-$(RUN)-AGLab.bak' WITH INIT;
CREATE AVAILABILITY GROUP ag1 WITH (CLUSTER_TYPE = NONE)
  FOR DATABASE AGLab
  REPLICA ON
    N'sql1' WITH (ENDPOINT_URL = N'tcp://sql1:5022', AVAILABILITY_MODE = SYNCHRONOUS_COMMIT, FAILOVER_MODE = MANUAL,
                  SEEDING_MODE = AUTOMATIC, SECONDARY_ROLE (ALLOW_CONNECTIONS = ALL)),
    N'sql2' WITH (ENDPOINT_URL = N'tcp://sql2:5022', AVAILABILITY_MODE = SYNCHRONOUS_COMMIT, FAILOVER_MODE = MANUAL,
                  SEEDING_MODE = AUTOMATIC, SECONDARY_ROLE (ALLOW_CONNECTIONS = ALL));
PRINT '3. sql1: AG ag1 created (synchronous commit, manual failover, automatic seeding, readable secondary)';
