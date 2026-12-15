USE AdventureWorks2022;
GO
-- Repetir el incidente
EXEC sp_recompile N'Lab.usp_ProductSalesHistory';
GO
SET STATISTICS IO ON;
EXEC Lab.usp_ProductSalesHistory @ProductID = 897;  -- primera llamada: producto pequeño
EXEC Lab.usp_ProductSalesHistory @ProductID = 870;  -- producto grande
SET STATISTICS IO OFF;
GO
EXEC Lab.usp_ProductSalesHistory @ProductID = 870;
GO 10
-- Estado del forzado en Query Store
SELECT p.plan_id,
       p.is_forced_plan,
       p.plan_forcing_type_desc,
       p.force_failure_count,
       p.last_force_failure_reason_desc,
       p.count_compiles,
       p.last_compile_start_time,
       p.last_execution_time
FROM sys.query_store_plan AS p
INNER JOIN sys.query_store_query AS q
    ON q.query_id = p.query_id
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
ORDER BY p.plan_id;
GO
-- Plan que está realmente en caché
SELECT ps.execution_count,
       qs.last_logical_reads,
       CASE WHEN CAST(qp.query_plan AS nvarchar(max)) LIKE N'%UsePlan="true"%'
            THEN N'Sí' ELSE N'No' END AS plan_forzado_por_query_store
FROM sys.dm_exec_procedure_stats AS ps
CROSS APPLY sys.dm_exec_query_plan(ps.plan_handle) AS qp
CROSS APPLY
(
    SELECT TOP (1) s.last_logical_reads
    FROM sys.dm_exec_query_stats AS s
    WHERE s.plan_handle = ps.plan_handle
) AS qs
WHERE ps.database_id = DB_ID()
  AND ps.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory');
GO
