-- [Paso 10] Esperas de paralelismo y configuración de MAXDOP
-- Parallelism wait statistics
SELECT
    wait_type,
    waiting_tasks_count,
    wait_time_ms,
    max_wait_time_ms,
    signal_wait_time_ms,
    wait_time_ms / NULLIF(waiting_tasks_count, 0) AS avg_wait_ms
FROM sys.dm_os_wait_stats
WHERE wait_type IN ('CXPACKET', 'CXCONSUMER', 'CXSYNC_PORT', 'CXSYNC_CONSUMER')
    AND waiting_tasks_count > 0
ORDER BY wait_time_ms DESC;
-- Current MAXDOP and parallelism settings
SELECT
    name AS configuration_option,
    value AS configured_value,
    value_in_use AS current_value,
    description
FROM sys.configurations
WHERE name IN ('max degree of parallelism', 'cost threshold for parallelism')
ORDER BY name;
-- Parallel query execution statistics
SELECT TOP 10
    qs.execution_count,
    qs.total_worker_time / 1000000.0 AS total_cpu_sec,
    qs.total_elapsed_time / 1000000.0 AS total_elapsed_sec,
    CAST(CAST(qs.total_worker_time AS DECIMAL(18,2))
         / NULLIF(qs.total_elapsed_time, 0) AS DECIMAL(10,2)) AS parallelism_factor,
    qs.max_dop,
    SUBSTRING(st.text, (qs.statement_start_offset/2)+1,
        ((CASE qs.statement_end_offset
            WHEN -1 THEN DATALENGTH(st.text)
            ELSE qs.statement_end_offset
        END - qs.statement_start_offset)/2) + 1) AS query_text
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
WHERE qs.max_dop > 1
ORDER BY qs.total_worker_time DESC;
