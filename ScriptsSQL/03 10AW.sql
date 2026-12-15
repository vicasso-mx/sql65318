USE AdventureWorks2022;
GO
-- 1. Quitar el forzado y aplicar un Query Store hint
DECLARE @query_id bigint, @plan_id bigint;

SELECT @query_id = p.query_id,
       @plan_id  = p.plan_id
FROM sys.query_store_plan AS p
INNER JOIN sys.query_store_query AS q
    ON q.query_id = p.query_id
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
  AND p.is_forced_plan = 1;

EXEC sys.sp_query_store_unforce_plan @query_id = @query_id, @plan_id = @plan_id;
EXEC sys.sp_query_store_set_hints  @query_id = @query_id, @query_hints = N'OPTION (RECOMPILE)';
GO
SELECT h.query_hint_id, h.query_id, h.query_hint_text, h.source_desc,
       h.query_hint_failure_count, h.last_query_hint_failure_reason_desc
FROM sys.query_store_query_hints AS h;
GO
-- 2. Medir con el hint activo
SET STATISTICS IO ON;
EXEC Lab.usp_ProductSalesHistory @ProductID = 897;
EXEC Lab.usp_ProductSalesHistory @ProductID = 870;
SET STATISTICS IO OFF;
GO
EXEC Lab.usp_ProductSalesHistory @ProductID = 870;
GO 5
EXEC Lab.usp_ProductSalesHistory @ProductID = 897;
GO 5
-- 3. Costo de compilación de la consulta
SELECT q.query_id,
       q.count_compiles,
       CAST(q.avg_compile_duration  / 1000.0 AS decimal(10,2)) AS avg_compile_ms,
       CAST(q.last_compile_duration / 1000.0 AS decimal(10,2)) AS last_compile_ms
FROM sys.query_store_query AS q
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory');
GO
-- 4. Decisión: retirar el hint y volver a forzar el plan Scan del baseline
DECLARE @query_id bigint, @plan_id bigint;

SELECT @query_id = q.query_id,
       @plan_id  = MIN(p.plan_id)
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
CROSS APPLY
(
    VALUES (CASE WHEN p.query_plan LIKE N'%Lookup="1"%' THEN N'Lookup' ELSE N'Scan' END)
) AS f(plan_shape)
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
  AND f.plan_shape = N'Scan'
GROUP BY q.query_id;

EXEC sys.sp_query_store_clear_hints @query_id = @query_id;
EXEC sys.sp_query_store_force_plan  @query_id = @query_id, @plan_id = @plan_id;

PRINT CONCAT(N'Hint retirado. Plan forzado de nuevo: plan_id = ', @plan_id);
GO
