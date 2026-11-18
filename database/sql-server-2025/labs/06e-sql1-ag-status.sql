-- LAB: 6. Read-scale availability group - sql1: write on the primary, check both replicas' health
SET NOCOUNT ON;
INSERT AGLab.dbo.admission (ward) VALUES ('D'), ('E');
WAITFOR DELAY '00:00:02';
PRINT '5. sql1 (primary): 2 more rows; the replicas as the primary sees them';
SELECT ar.replica_server_name AS replica, rs.role_desc AS role, ds.synchronization_state_desc AS sync_state,
       ds.synchronization_health_desc AS health, ds.log_send_queue_size AS send_queue_kb, ds.redo_queue_size AS redo_queue_kb
FROM sys.dm_hadr_database_replica_states ds
JOIN sys.availability_replicas ar ON ar.replica_id = ds.replica_id
JOIN sys.dm_hadr_availability_replica_states rs ON rs.replica_id = ds.replica_id
ORDER BY ar.replica_server_name;
