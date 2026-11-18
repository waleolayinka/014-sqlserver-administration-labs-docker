-- LAB: 6. Manual failover - step 4 on the new primary: with a synchronized secondary again, writes commit
SET NOCOUNT ON;
INSERT AGLab.dbo.admission (ward) VALUES ('F-after-failover');
PRINT '10. sql2 (primary) takes writes again';
SELECT 'sql2 (primary)' AS replica, COUNT(*) AS admissions, MAX(id) AS newest_id FROM AGLab.dbo.admission;
