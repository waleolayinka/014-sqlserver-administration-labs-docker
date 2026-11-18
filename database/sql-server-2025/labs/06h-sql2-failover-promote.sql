-- LAB: 6. Manual failover - step 2 on the target: promote sql2
-- It can't take a write yet: REQUIRED_SYNCHRONIZED_SECONDARIES_TO_COMMIT = 1 and sql1 isn't a secondary again yet,
-- so a commit now fails with 988 ("lacks a quorum of nodes"). That is the setting doing its job: no commit that
-- exists on only one replica. Zero data loss costs availability while the partner is gone.
SET NOCOUNT ON;
ALTER AVAILABILITY GROUP ag1 FORCE_FAILOVER_ALLOW_DATA_LOSS;
WAITFOR DELAY '00:00:03';
PRINT '8. sql2 promoted to primary';
SELECT ar.replica_server_name AS replica, rs.role_desc AS role
FROM sys.dm_hadr_availability_replica_states rs JOIN sys.availability_replicas ar ON ar.replica_id = rs.replica_id;
BEGIN TRY
  INSERT AGLab.dbo.admission (ward) VALUES ('too-early');
  PRINT '   UNEXPECTED: committed with no synchronized secondary';
END TRY
BEGIN CATCH PRINT '   a write before sql1 rejoins is refused, as expected: ' + CAST(ERROR_NUMBER() AS varchar) + ' ' + LEFT(ERROR_MESSAGE(), 90); END CATCH;
