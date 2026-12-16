-- [Paso 6] Ejecutar con el producto de muchas filas (870) reutilizando el plan en caché
USE AdventureWorks2025;
GO
-- Execute with ProductID 870 (about 328,000 rows) using the SAME cached plan
EXEC Lab06.GetOrdersByProduct @ProductID = 870;
GO
-- Check performance metrics
SELECT
    qs.execution_count,
    qs.last_rows,
    qs.last_logical_reads,
    qs.total_logical_reads / qs.execution_count AS avg_logical_reads,
    qs.last_worker_time / 1000.0 AS last_cpu_ms,
    qs.last_grant_kb,
    qs.last_used_grant_kb,
    qs.last_spills,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:ParameterList/p:ColumnReference/@ParameterCompiledValue)[1]', 'varchar(20)') AS compiled_value,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:StmtSimple/@StatementEstRows)[1]', 'float') AS estimated_rows,
    qp.query_plan
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) AS qp
WHERE st.objectid = OBJECT_ID(N'Lab06.GetOrdersByProduct')
  AND st.dbid = DB_ID();
GO
