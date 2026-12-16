-- [Paso 7] Aplicar OPTION (RECOMPILE) y comprobar los planes en Query Store
USE AdventureWorks2025;
GO
CREATE OR ALTER PROCEDURE Lab06.GetOrdersByProduct
    @ProductID INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT OrderLineID, SalesOrderID, CustomerID, OrderDate, LineTotal, Status
    FROM Lab06.OrderLines
    WHERE ProductID = @ProductID
    ORDER BY OrderDate DESC
    OPTION (RECOMPILE);
END;
GO
-- Clear cache and test again
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
-- Test with small dataset
EXEC Lab06.GetOrdersByProduct @ProductID = 897;
GO
-- Test with large dataset
EXEC Lab06.GetOrdersByProduct @ProductID = 870;
GO
-- One plan per parameter value, captured by Query Store
SELECT
    q.query_id,
    p.plan_id,
    CASE WHEN qt.query_sql_text LIKE N'%RECOMPILE%' THEN 'Con RECOMPILE' ELSE 'Original' END AS query_version,
    ap.access_pattern,
    p.count_compiles,
    SUM(rs.count_executions) AS executions,
    MAX(rs.max_rowcount) AS max_rows,
    MAX(rs.max_logical_io_reads) AS max_logical_reads,
    MAX(rs.max_cpu_time) / 1000.0 AS max_cpu_ms
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_query_text AS qt
    ON qt.query_text_id = q.query_text_id
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
INNER JOIN sys.query_store_runtime_stats AS rs
    ON rs.plan_id = p.plan_id
CROSS APPLY (SELECT CASE
                 WHEN p.query_plan LIKE N'%Lookup="1"%' THEN 'Seek + Key Lookup'
                 WHEN p.query_plan LIKE N'%Clustered Index Scan%' THEN 'Clustered Index Scan'
                 ELSE 'Otro'
             END AS access_pattern) AS ap
WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersByProduct')
GROUP BY q.query_id, p.plan_id,
         CASE WHEN qt.query_sql_text LIKE N'%RECOMPILE%' THEN 'Con RECOMPILE' ELSE 'Original' END,
         ap.access_pattern, p.count_compiles
ORDER BY q.query_id, p.plan_id;
GO
