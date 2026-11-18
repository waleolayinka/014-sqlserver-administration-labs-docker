-- LAB: 6. Manual failover (CLUSTER_TYPE = NONE) - step 1 on the old primary: synchronized? then take the AG offline
-- With no cluster manager there is no automatic failover. The documented manual one, with no data loss:
--   1) old primary: REQUIRED_SYNCHRONIZED_SECONDARIES_TO_COMMIT = 1 (a commit needs a synchronized secondary), OFFLINE
--   2) target:      FORCE_FAILOVER_ALLOW_DATA_LOSS - loses nothing here, because the target was synchronized
--   3) old primary: SET (ROLE = SECONDARY), then RESUME data movement
-- (Lab note: SET (ROLE = SECONDARY) on a running primary fails with 41104 - the AG must be offline first.)
SET NOCOUNT ON;
SELECT ar.replica_server_name AS replica, ds.synchronization_state_desc AS sync_state
FROM sys.dm_hadr_database_replica_states ds JOIN sys.availability_replicas ar ON ar.replica_id = ds.replica_id;
IF EXISTS (SELECT 1 FROM sys.dm_hadr_database_replica_states WHERE synchronization_state_desc <> 'SYNCHRONIZED')
  THROW 50001, 'not every replica is SYNCHRONIZED - failing over now would lose data', 1;
ALTER AVAILABILITY GROUP ag1 SET (REQUIRED_SYNCHRONIZED_SECONDARIES_TO_COMMIT = 1);
ALTER AVAILABILITY GROUP ag1 OFFLINE;
PRINT '7. sql1: synchronized, commits now need a synchronized secondary, AG taken offline here';
