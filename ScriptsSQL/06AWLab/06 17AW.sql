-- [Paso 12] Verificar el plan forzado
USE AdventureWorks2025;
GO
SELECT
    q.query_id,
    p.plan_id,
    p.is_forced_plan,
    p.plan_forcing_type_desc,
    p.force_failure_count,
    p.last_force_failure_reason_desc,
    OBJECT_NAME(q.object_id) AS procedure_name
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersByProduct_Stable')
  AND p.is_forced_plan = 1;
GO
-- Test that the forced plan is used, even for small products
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
EXEC Lab06.GetOrdersByProduct_Stable @ProductID = 897;
EXEC Lab06.GetOrdersByProduct_Stable @ProductID = 707;
GO
