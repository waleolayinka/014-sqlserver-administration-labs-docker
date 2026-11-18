-- LAB: 6. Manual failover - step 5 on the new secondary: it has the row written on sql2 after the failover
SET NOCOUNT ON;
WAITFOR DELAY '00:00:02';
PRINT '11. sql1 (secondary) reads the row the new primary wrote';
SELECT 'sql1 (secondary)' AS replica, COUNT(*) AS admissions, MAX(id) AS newest_id FROM AGLab.dbo.admission;
-- REQUIRED_SYNCHRONIZED_SECONDARIES_TO_COMMIT stays 1: if the only secondary is down, the primary stops taking
-- commits (step 2 showed it). Set it back to 0 to favour availability over zero data loss.
