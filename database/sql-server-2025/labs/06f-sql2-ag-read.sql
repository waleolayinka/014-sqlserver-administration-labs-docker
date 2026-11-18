-- LAB: 6. Read-scale availability group - sql2: the secondary sees the primary's new rows (synchronous commit)
SET NOCOUNT ON;
PRINT '6. sql2 (secondary): reads the replicated rows';
SELECT 'sql2 (secondary)' AS replica, COUNT(*) AS admissions FROM AGLab.dbo.admission;
