-- [Paso 13] Comparar esperas y trabajo por ejecución
USE AdventureWorks2025;
GO
-- Wait statistics after the fix
SELECT TOP 10 *
FROM dbo.vwWaitStatsAnalysis
ORDER BY wait_time_ms DESC;
-- Aggregate wait metrics (benign waits already excluded by the view)
SELECT
    SUM(wait_time_ms) AS total_wait_ms,
    SUM(signal_wait_ms) AS total_signal_wait_ms,
    CAST(100.0 * SUM(signal_wait_ms) / NULLIF(SUM(wait_time_ms), 0) AS DECIMAL(5,2))
        AS signal_wait_pct
FROM dbo.vwWaitStatsAnalysis;
-- Work per execution of the promotion report (compare with step 7)
SELECT
    qs.execution_count,
    qs.total_logical_reads / qs.execution_count AS avg_logical_reads,
    qs.total_worker_time / qs.execution_count / 1000.0 AS avg_cpu_ms,
    SUBSTRING(st.text, (qs.statement_start_offset/2)+1,
        ((CASE qs.statement_end_offset
            WHEN -1 THEN DATALENGTH(st.text)
            ELSE qs.statement_end_offset
        END - qs.statement_start_offset)/2) + 1) AS query_text
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
WHERE st.objectid = OBJECT_ID('dbo.GenerateResourcePressure')
  AND st.dbid = DB_ID()
ORDER BY qs.execution_count DESC;
