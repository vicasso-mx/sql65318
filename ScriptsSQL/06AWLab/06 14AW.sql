-- [Paso 11] Analizar las variantes PSP en Query Store
USE AdventureWorks2025;
GO
SELECT
    qv.parent_query_id,
    qv.dispatcher_plan_id,
    qv.query_variant_query_id,
    p.plan_id,
    ap.access_pattern,
    SUM(rs.count_executions) AS executions,
    SUM(rs.avg_logical_io_reads * rs.count_executions) / SUM(rs.count_executions) AS avg_logical_reads,
    MAX(rs.max_rowcount) AS max_rows,
    CAST(RIGHT(qt.query_sql_text, 220) AS NVARCHAR(220)) AS variant_text
FROM sys.query_store_query_variant AS qv
INNER JOIN sys.query_store_query AS parent
    ON parent.query_id = qv.parent_query_id
INNER JOIN sys.query_store_query AS q
    ON q.query_id = qv.query_variant_query_id
INNER JOIN sys.query_store_query_text AS qt
    ON qt.query_text_id = q.query_text_id
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
INNER JOIN sys.query_store_runtime_stats AS rs
    ON rs.plan_id = p.plan_id
CROSS APPLY (SELECT CASE
                 WHEN p.query_plan LIKE N'%Lookup="1"%' THEN 'Seek + Key Lookup'
                 WHEN p.query_plan LIKE N'%Clustered Index Scan%' THEN 'Clustered Index Scan'
                 ELSE 'Otro'
             END AS access_pattern) AS ap
WHERE parent.object_id = OBJECT_ID(N'Lab06.GetOrdersByProduct_PSP')
GROUP BY qv.parent_query_id, qv.dispatcher_plan_id, qv.query_variant_query_id,
         p.plan_id, ap.access_pattern, CAST(RIGHT(qt.query_sql_text, 220) AS NVARCHAR(220))
ORDER BY qv.query_variant_query_id;
GO
