-- [Paso 7] Consultas con más E/S en la caché de planes
-- Top queries by I/O usage
SELECT TOP 20
    qs.execution_count,
    qs.total_logical_reads,
    qs.total_logical_reads / qs.execution_count AS avg_logical_reads,
    qs.total_physical_reads,
    qs.total_logical_writes,
    qs.total_elapsed_time / 1000000.0 AS total_elapsed_sec,
    qs.total_worker_time / 1000000.0 AS total_cpu_sec,
    qs.total_worker_time / qs.execution_count / 1000.0 AS avg_cpu_ms,
    SUBSTRING(st.text, (qs.statement_start_offset/2)+1,
        ((CASE qs.statement_end_offset
            WHEN -1 THEN DATALENGTH(st.text)
            ELSE qs.statement_end_offset
        END - qs.statement_start_offset)/2) + 1) AS query_text,
    qp.query_plan,
    qs.creation_time,
    qs.last_execution_time
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) AS qp
WHERE st.text NOT LIKE '%sys.dm_exec_query_stats%'
ORDER BY qs.total_logical_reads DESC;
