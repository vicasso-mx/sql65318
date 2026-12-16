USE AdventureWorks2022;
GO
-- 1. Estado y ocupación
SELECT actual_state_desc,
       desired_state_desc,
       readonly_reason,
       current_storage_size_mb,
       max_storage_size_mb,
       CAST(100.0 * current_storage_size_mb / NULLIF(max_storage_size_mb, 0) AS decimal(5,2)) AS pct_used,
       query_capture_mode_desc,
       interval_length_minutes,
       flush_interval_seconds,
       stale_query_threshold_days,
       size_based_cleanup_mode_desc
FROM sys.database_query_store_options;
GO
-- 2. Inventario de Query Store
SELECT (SELECT COUNT(*) FROM sys.query_store_query)                         AS queries,
       (SELECT COUNT(*) FROM sys.query_store_plan)                          AS plans,
       (SELECT COUNT(*) FROM sys.query_store_plan WHERE is_forced_plan = 1) AS forced_plans,
       (SELECT COUNT(*) FROM sys.query_store_runtime_stats_interval)        AS intervals,
       (SELECT COUNT(*) FROM sys.query_store_query_hints)                   AS hints;
GO
-- 3. Esperas por plan del procedimiento
SELECT p.plan_id,
       p.is_forced_plan,
       ws.wait_category_desc,
       SUM(ws.total_query_wait_time_ms) AS total_wait_ms
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
INNER JOIN sys.query_store_wait_stats AS ws
    ON ws.plan_id = p.plan_id
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
GROUP BY p.plan_id, p.is_forced_plan, ws.wait_category_desc
ORDER BY p.plan_id, total_wait_ms DESC;
GO
-- 4. Top 5 consultas de la base por lecturas acumuladas
SELECT TOP (5)
       q.query_id,
       COALESCE(OBJECT_SCHEMA_NAME(q.object_id) + N'.' + OBJECT_NAME(q.object_id), N'(ad hoc)') AS object_name,
       LEFT(qt.query_sql_text, 80) AS query_text,
       t.executions,
       t.total_logical_reads
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_query_text AS qt
    ON qt.query_text_id = q.query_text_id
CROSS APPLY
(
    SELECT SUM(rs.count_executions)                                       AS executions,
           CAST(SUM(rs.avg_logical_io_reads * rs.count_executions) AS bigint) AS total_logical_reads
    FROM sys.query_store_plan AS p
    INNER JOIN sys.query_store_runtime_stats AS rs
        ON rs.plan_id = p.plan_id
    WHERE p.query_id = q.query_id
) AS t
WHERE qt.query_sql_text NOT LIKE N'%query_store%'
ORDER BY t.total_logical_reads DESC;
GO
