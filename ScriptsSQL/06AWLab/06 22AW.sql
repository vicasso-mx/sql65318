-- [Paso 15] Informe integral de comparación de rendimiento desde Query Store
USE AdventureWorks2025;
GO
-- Detail per plan
WITH plan_stats AS
(
    SELECT
        OBJECT_NAME(COALESCE(NULLIF(q.object_id, 0), parent.object_id)) AS procedure_name,
        q.query_id,
        p.plan_id,
        CASE WHEN qv.query_variant_query_id IS NULL THEN 0 ELSE 1 END AS is_psp_variant,
        p.is_forced_plan,
        ap.access_pattern,
        SUM(rs.count_executions) AS executions,
        SUM(rs.avg_logical_io_reads * rs.count_executions) / SUM(rs.count_executions) AS avg_logical_reads,
        MAX(rs.max_logical_io_reads) AS max_logical_reads,
        SUM(rs.avg_cpu_time * rs.count_executions) / SUM(rs.count_executions) / 1000.0 AS avg_cpu_ms,
        SUM(rs.avg_duration * rs.count_executions) / SUM(rs.count_executions) / 1000.0 AS avg_duration_ms,
        MAX(rs.max_query_max_used_memory) * 8 AS max_used_memory_kb,
        MAX(rs.max_tempdb_space_used) * 8 AS max_tempdb_kb
    FROM sys.query_store_query AS q
    INNER JOIN sys.query_store_plan AS p
        ON p.query_id = q.query_id
    INNER JOIN sys.query_store_runtime_stats AS rs
        ON rs.plan_id = p.plan_id
    LEFT JOIN sys.query_store_query_variant AS qv
        ON qv.query_variant_query_id = q.query_id
    LEFT JOIN sys.query_store_query AS parent
        ON parent.query_id = qv.parent_query_id
    CROSS APPLY (SELECT CASE
                     WHEN p.query_plan LIKE N'%Lookup="1"%' THEN 'Seek + Key Lookup'
                     WHEN p.query_plan LIKE N'%Clustered Index Scan%' THEN 'Clustered Index Scan'
                     WHEN p.query_plan LIKE N'%Dispatcher%' THEN 'PSP Dispatcher'
                     ELSE 'Otro'
                 END AS access_pattern) AS ap
    WHERE OBJECT_SCHEMA_NAME(COALESCE(NULLIF(q.object_id, 0), parent.object_id)) = N'Lab06'
    GROUP BY COALESCE(NULLIF(q.object_id, 0), parent.object_id),
             q.query_id, p.plan_id, qv.query_variant_query_id, p.is_forced_plan, ap.access_pattern
)
SELECT *
FROM plan_stats
ORDER BY procedure_name, query_id, plan_id;
GO
-- Summary per procedure
WITH plan_stats AS
(
    SELECT
        OBJECT_NAME(COALESCE(NULLIF(q.object_id, 0), parent.object_id)) AS procedure_name,
        p.plan_id,
        rs.count_executions,
        rs.avg_logical_io_reads,
        rs.max_logical_io_reads,
        rs.max_tempdb_space_used
    FROM sys.query_store_query AS q
    INNER JOIN sys.query_store_plan AS p
        ON p.query_id = q.query_id
    INNER JOIN sys.query_store_runtime_stats AS rs
        ON rs.plan_id = p.plan_id
    LEFT JOIN sys.query_store_query_variant AS qv
        ON qv.query_variant_query_id = q.query_id
    LEFT JOIN sys.query_store_query AS parent
        ON parent.query_id = qv.parent_query_id
    WHERE OBJECT_SCHEMA_NAME(COALESCE(NULLIF(q.object_id, 0), parent.object_id)) = N'Lab06'
)
SELECT
    procedure_name,
    COUNT(DISTINCT plan_id) AS plans,
    SUM(count_executions) AS executions,
    CAST(SUM(avg_logical_io_reads * count_executions) / SUM(count_executions) AS DECIMAL(18,0)) AS avg_logical_reads,
    MAX(max_logical_io_reads) AS worst_logical_reads,
    MAX(max_tempdb_space_used) * 8 AS worst_tempdb_kb
FROM plan_stats
GROUP BY procedure_name
ORDER BY worst_logical_reads DESC;
GO
