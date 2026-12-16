-- [Paso 12] Comparar los planes en Query Store y forzar el de mejor peor caso
USE AdventureWorks2025;
GO
-- Candidate plans for the same query
SELECT
    q.query_id,
    p.plan_id,
    ap.access_pattern,
    SUM(rs.count_executions) AS executions,
    MIN(rs.min_logical_io_reads) AS min_logical_reads,
    MAX(rs.max_logical_io_reads) AS max_logical_reads,
    MAX(rs.max_duration) / 1000.0 AS max_duration_ms
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
INNER JOIN sys.query_store_runtime_stats AS rs
    ON rs.plan_id = p.plan_id
CROSS APPLY (SELECT CASE
                 WHEN p.query_plan LIKE N'%Lookup="1"%' THEN 'Seek + Key Lookup'
                 WHEN p.query_plan LIKE N'%Clustered Index Scan%' THEN 'Clustered Index Scan'
                 ELSE 'Otro'
             END AS access_pattern) AS ap
WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersByProduct_Stable')
GROUP BY q.query_id, p.plan_id, ap.access_pattern
ORDER BY max_logical_reads;
GO
-- Force the plan with the lowest worst case
DECLARE @query_id BIGINT, @plan_id BIGINT;

SELECT TOP (1)
       @query_id = q.query_id,
       @plan_id  = p.plan_id
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
INNER JOIN sys.query_store_runtime_stats AS rs
    ON rs.plan_id = p.plan_id
WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersByProduct_Stable')
GROUP BY q.query_id, p.plan_id
ORDER BY MAX(rs.max_logical_io_reads) ASC;

EXEC sys.sp_query_store_force_plan @query_id = @query_id, @plan_id = @plan_id;

SELECT @query_id AS forced_query_id, @plan_id AS forced_plan_id;
GO
