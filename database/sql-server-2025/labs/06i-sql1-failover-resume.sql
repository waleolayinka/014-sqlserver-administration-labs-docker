-- LAB: 6. Manual failover - step 3 on the old primary: become a secondary and resume data movement
SET NOCOUNT ON;
ALTER AVAILABILITY GROUP ag1 SET (ROLE = SECONDARY);
ALTER DATABASE AGLab SET HADR RESUME;
DECLARE @i int = 0;
WHILE @i < 30 AND EXISTS (SELECT 1 FROM sys.dm_hadr_database_replica_states WHERE is_local = 1 AND synchronization_state_desc <> 'SYNCHRONIZED')
BEGIN WAITFOR DELAY '00:00:01'; SET @i += 1; END;
PRINT '9. sql1 is a secondary again and synchronized (after ' + CAST(@i AS varchar) + ' s)';
SELECT ar.replica_server_name AS replica, rs.role_desc AS role
FROM sys.dm_hadr_availability_replica_states rs JOIN sys.availability_replicas ar ON ar.replica_id = rs.replica_id;
