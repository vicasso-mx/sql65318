-- [Paso 13] Analizar el ajuste de memoria en Query Store
USE AdventureWorks2025;
GO
-- Memory usage and tempdb spills per plan and interval
SELECT
    q.query_id,
    p.plan_id,
    rsi.start_time AS interval_start,
    rs.count_executions,
    rs.avg_query_max_used_memory * 8 AS avg_used_memory_kb,
    rs.max_query_max_used_memory * 8 AS max_used_memory_kb,
    rs.avg_tempdb_space_used * 8 AS avg_tempdb_kb,
    rs.max_tempdb_space_used * 8 AS max_tempdb_kb,
    rs.avg_duration / 1000.0 AS avg_duration_ms
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
INNER JOIN sys.query_store_runtime_stats AS rs
    ON rs.plan_id = p.plan_id
INNER JOIN sys.query_store_runtime_stats_interval AS rsi
    ON rsi.runtime_stats_interval_id = rs.runtime_stats_interval_id
WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersSorted')
ORDER BY rsi.start_time, p.plan_id;
GO
-- Persisted memory grant feedback
SELECT
    pf.plan_feedback_id,
    pf.plan_id,
    pf.feature_desc,
    pf.feedback_data,
    pf.state_desc,
    pf.create_time,
    pf.last_updated_time
FROM sys.query_store_plan_feedback AS pf
WHERE pf.plan_id IN (
    SELECT p.plan_id
    FROM sys.query_store_plan AS p
    INNER JOIN sys.query_store_query AS q
        ON q.query_id = p.query_id
    WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersSorted')
);
GO
