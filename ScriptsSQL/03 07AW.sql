USE AdventureWorks2022;
GO
SELECT q.query_id,
       p.plan_id,
       p.is_forced_plan,
       s.executions,
       s.avg_logical_reads,
       s.max_logical_reads,
       s.avg_duration_ms,
       s.avg_cpu_ms,
       f.plan_shape,
       s.first_execution,
       s.last_execution
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
CROSS APPLY
(
    -- Estadísticas agregadas de TODOS los intervalos de este plan
    SELECT SUM(rs.count_executions) AS executions,
           CAST(SUM(rs.avg_logical_io_reads * rs.count_executions)
                / NULLIF(SUM(rs.count_executions), 0) AS decimal(18,0))          AS avg_logical_reads,
           CAST(MAX(rs.max_logical_io_reads) AS decimal(18,0))                    AS max_logical_reads,
           CAST(SUM(rs.avg_duration * rs.count_executions)
                / NULLIF(SUM(rs.count_executions), 0) / 1000.0 AS decimal(18,2)) AS avg_duration_ms,
           CAST(SUM(rs.avg_cpu_time * rs.count_executions)
                / NULLIF(SUM(rs.count_executions), 0) / 1000.0 AS decimal(18,2)) AS avg_cpu_ms,
           MIN(rs.first_execution_time) AS first_execution,
           MAX(rs.last_execution_time)  AS last_execution
    FROM sys.query_store_runtime_stats AS rs
    WHERE rs.plan_id = p.plan_id
) AS s
CROSS APPLY
(
    -- Forma del plan a partir de su XML
    VALUES (CASE
                WHEN p.query_plan LIKE N'%Lookup="1"%'
                    THEN N'Index Seek + Key Lookup (Nested Loops)'
                WHEN p.query_plan LIKE N'%PhysicalOp="Clustered Index Scan"%'
                    THEN N'Clustered Index Scan + Join'
                ELSE N'Otro'
            END)
) AS f(plan_shape)
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
ORDER BY q.query_id, s.avg_logical_reads;
GO
