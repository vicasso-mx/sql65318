-- [Paso 14] Informe de baseline de rendimiento
USE AdventureWorks2025;
GO
-- Performance baseline report
SELECT
    'System Information' AS section,
    @@SERVERNAME AS server_name,
    @@VERSION AS sql_version,
    (SELECT sqlserver_start_time FROM sys.dm_os_sys_info) AS start_time,
    (SELECT cpu_count FROM sys.dm_os_sys_info) AS cpu_count,
    CAST((SELECT physical_memory_kb / 1024.0 / 1024 FROM sys.dm_os_sys_info)
         AS DECIMAL(10,2)) AS memory_gb;
-- Top wait categories summary
SELECT
    'Wait Categories' AS section,
    bottleneck_category,
    COUNT(*) AS wait_type_count,
    SUM(wait_time_ms) AS total_wait_ms,
    SUM(pct_total_waits) AS pct_of_waits
FROM dbo.vwWaitStatsAnalysis
GROUP BY bottleneck_category
ORDER BY total_wait_ms DESC;
-- Top I/O intensive databases
SELECT TOP 5
    'I/O Performance' AS section,
    DB_NAME(database_id) AS database_name,
    SUM(num_of_reads + num_of_writes) AS total_io_operations,
    SUM(num_of_bytes_read + num_of_bytes_written) / 1024 / 1024 AS total_mb,
    SUM(io_stall_read_ms) / NULLIF(SUM(num_of_reads), 0) AS avg_read_latency_ms,
    SUM(io_stall_write_ms) / NULLIF(SUM(num_of_writes), 0) AS avg_write_latency_ms
FROM sys.dm_io_virtual_file_stats(NULL, NULL)
GROUP BY database_id
ORDER BY total_io_operations DESC;
-- Memory health summary
SELECT
    'Memory Status' AS section,
    'Page life expectancy' AS counter_name,
    CAST(cntr_value AS DECIMAL(18,2)) AS current_value,
    CASE WHEN cntr_value < 300 THEN 'Critical'
         WHEN cntr_value < 1000 THEN 'Warning'
         ELSE 'Healthy' END AS health_status
FROM sys.dm_os_performance_counters
WHERE object_name LIKE '%Buffer Manager%'
  AND counter_name = 'Page life expectancy'
UNION ALL
SELECT
    'Memory Status',
    'Buffer cache hit ratio (%)',
    CAST(100.0 * v.cntr_value / NULLIF(b.cntr_value, 0) AS DECIMAL(18,2)),
    CASE WHEN 100.0 * v.cntr_value / NULLIF(b.cntr_value, 0) < 90 THEN 'Poor'
         WHEN 100.0 * v.cntr_value / NULLIF(b.cntr_value, 0) < 95 THEN 'Fair'
         ELSE 'Good' END
FROM sys.dm_os_performance_counters AS v
INNER JOIN sys.dm_os_performance_counters AS b
    ON b.object_name = v.object_name
   AND b.counter_name = 'Buffer cache hit ratio base'
WHERE v.object_name LIKE '%Buffer Manager%'
  AND v.counter_name = 'Buffer cache hit ratio';
