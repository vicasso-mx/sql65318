-- [Paso 14] Alternativa moderna: Query Store hints
USE AdventureWorks2025;
GO
DECLARE @query_id BIGINT;

SELECT TOP (1) @query_id = q.query_id
FROM sys.query_store_query AS q
WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersByProduct_PSP')
  AND q.query_id NOT IN (SELECT query_variant_query_id FROM sys.query_store_query_variant)
ORDER BY q.query_id;

EXEC sys.sp_query_store_set_hints
    @query_id = @query_id,
    @query_hints = N'OPTION (USE HINT (''DISABLE_PARAMETER_SNIFFING''))';

SELECT query_hint_id, query_id, query_hint_text, query_hint_failure_count,
       last_query_hint_failure_reason_desc, source_desc
FROM sys.query_store_query_hints
WHERE query_id = @query_id;
GO
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 870;
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 897;
GO
-- The cached plan shows the Query Store hint
SELECT
    qs.execution_count,
    qs.total_logical_reads / qs.execution_count AS avg_logical_reads,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:StmtSimple/@QueryStoreStatementHintText)[1]', 'nvarchar(400)') AS query_store_hint_text,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:StmtSimple/@StatementEstRows)[1]', 'float') AS estimated_rows,
    qp.query_plan
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) AS qp
WHERE st.objectid = OBJECT_ID(N'Lab06.GetOrdersByProduct_PSP')
  AND st.dbid = DB_ID();
GO
-- Remove the Query Store hint
DECLARE @query_id BIGINT;

SELECT TOP (1) @query_id = h.query_id
FROM sys.query_store_query_hints AS h
INNER JOIN sys.query_store_query AS q
    ON q.query_id = h.query_id
WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersByProduct_PSP');

IF @query_id IS NOT NULL
    EXEC sys.sp_query_store_clear_hints @query_id = @query_id;
GO
