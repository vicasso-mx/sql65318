USE AdventureWorks2022;
GO
DECLARE @query_id bigint, @plan_id bigint;

SELECT TOP (1)
       @query_id = q.query_id,
       @plan_id  = p.plan_id
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
CROSS APPLY
(
    SELECT MAX(rs.max_logical_io_reads) AS max_logical_reads
    FROM sys.query_store_runtime_stats AS rs
    WHERE rs.plan_id = p.plan_id
) AS s
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
ORDER BY s.max_logical_reads ASC;

PRINT CONCAT(N'Forzando plan_id = ', @plan_id, N' para query_id = ', @query_id);

EXEC sys.sp_query_store_force_plan @query_id = @query_id, @plan_id = @plan_id;
GO
-- Estado de forzado de los planes del procedimiento
SELECT p.query_id, p.plan_id, p.is_forced_plan, p.plan_forcing_type_desc
FROM sys.query_store_plan AS p
INNER JOIN sys.query_store_query AS q
    ON q.query_id = p.query_id
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
ORDER BY p.plan_id;
GO
