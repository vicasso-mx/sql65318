-- [Paso 9] Concesiones de memoria (ejecutar mientras corre la carga)
-- Current memory grants
SELECT
    mg.session_id,
    mg.request_id,
    mg.requested_memory_kb / 1024 AS requested_memory_mb,
    mg.granted_memory_kb / 1024 AS granted_memory_mb,
    mg.used_memory_kb / 1024 AS used_memory_mb,
    mg.max_used_memory_kb / 1024 AS max_used_memory_mb,
    mg.grant_time,
    mg.timeout_sec,
    mg.resource_semaphore_id,
    mg.wait_time_ms,
    mg.wait_order,
    r.status,
    r.command,
    SUBSTRING(st.text, (r.statement_start_offset/2)+1,
        ((CASE r.statement_end_offset
            WHEN -1 THEN DATALENGTH(st.text)
            ELSE r.statement_end_offset
        END - r.statement_start_offset)/2) + 1) AS query_text
FROM sys.dm_exec_query_memory_grants AS mg
LEFT JOIN sys.dm_exec_requests AS r
    ON mg.session_id = r.session_id
    AND mg.request_id = r.request_id
OUTER APPLY sys.dm_exec_sql_text(r.sql_handle) AS st
ORDER BY mg.granted_memory_kb DESC;
-- Check for queries waiting for memory grants
SELECT
    COUNT(*) AS queries_waiting_for_memory,
    SUM(requested_memory_kb) / 1024 AS total_requested_mb
FROM sys.dm_exec_query_memory_grants
WHERE grant_time IS NULL;
