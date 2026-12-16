-- [Paso 8] Memoria: clerks, PLE, hit ratio y contadores por segundo
-- Memory clerks and buffer pool usage
SELECT
    type AS clerk_type,
    SUM(pages_kb) / 1024 AS memory_mb,
    SUM(pages_kb) / 1024.0 /
        (SELECT SUM(pages_kb) / 1024.0 FROM sys.dm_os_memory_clerks) * 100 AS pct_total
FROM sys.dm_os_memory_clerks
GROUP BY type
HAVING SUM(pages_kb) / 1024 > 10
ORDER BY memory_mb DESC;
-- Page life expectancy and buffer cache hit ratio (point-in-time values)
SELECT
    'Page life expectancy' AS counter_name,
    CAST(ple.cntr_value AS DECIMAL(18,2)) AS value,
    CASE
        WHEN ple.cntr_value < 300 THEN 'Critical - Memory Pressure'
        WHEN ple.cntr_value < 1000 THEN 'Warning - Monitor Closely'
        ELSE 'Healthy'
    END AS status
FROM sys.dm_os_performance_counters AS ple
WHERE ple.object_name LIKE '%Buffer Manager%'
  AND ple.counter_name = 'Page life expectancy'
UNION ALL
SELECT
    'Buffer cache hit ratio (%)',
    CAST(100.0 * v.cntr_value / NULLIF(b.cntr_value, 0) AS DECIMAL(18,2)),
    CASE
        WHEN 100.0 * v.cntr_value / NULLIF(b.cntr_value, 0) < 95 THEN 'Warning'
        ELSE 'Healthy'
    END
FROM sys.dm_os_performance_counters AS v
INNER JOIN sys.dm_os_performance_counters AS b
    ON b.object_name = v.object_name
   AND b.counter_name = 'Buffer cache hit ratio base'
WHERE v.object_name LIKE '%Buffer Manager%'
  AND v.counter_name = 'Buffer cache hit ratio';
-- Per-second counters: two samples 10 seconds apart
DECLARE @sample TABLE (counter_name NVARCHAR(128), cntr_value BIGINT);
INSERT INTO @sample (counter_name, cntr_value)
SELECT RTRIM(counter_name), cntr_value
FROM sys.dm_os_performance_counters
WHERE object_name LIKE '%Buffer Manager%'
  AND counter_name IN ('Lazy writes/sec', 'Page reads/sec', 'Page writes/sec');
WAITFOR DELAY '00:00:10';
SELECT
    s.counter_name,
    CAST((pc.cntr_value - s.cntr_value) / 10.0 AS DECIMAL(18,2)) AS per_second,
    CASE
        WHEN s.counter_name = 'Lazy writes/sec'
             AND (pc.cntr_value - s.cntr_value) / 10.0 > 20 THEN 'Warning - Memory Pressure'
        ELSE 'Normal'
    END AS status
FROM @sample AS s
INNER JOIN sys.dm_os_performance_counters AS pc
    ON RTRIM(pc.counter_name) = s.counter_name
   AND pc.object_name LIKE '%Buffer Manager%'
ORDER BY s.counter_name;
