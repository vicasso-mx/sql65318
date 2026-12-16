-- [Paso 9] Provocar una concesión de memoria insuficiente (spill a tempdb)
USE AdventureWorks2025;
GO
-- Create procedure with sorting that may cause memory spills
CREATE OR ALTER PROCEDURE Lab06.GetOrdersSorted
    @MinLineTotal DECIMAL(19,2)
AS
BEGIN
    SET NOCOUNT ON;

    SELECT OrderLineID, ProductID, OrderDate, LineTotal, Status
    FROM Lab06.OrderLines
    WHERE LineTotal > @MinLineTotal
    ORDER BY OrderDetails, LineTotal;
END;
GO
-- How many rows for each parameter value?
SELECT SUM(CASE WHEN LineTotal > 20000 THEN 1 ELSE 0 END) AS rows_over_20000,
       SUM(CASE WHEN LineTotal > 1000  THEN 1 ELSE 0 END) AS rows_over_1000,
       COUNT(*) AS total_rows
FROM Lab06.OrderLines;
GO
-- Clear cache
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
SET STATISTICS IO ON;
SET STATISTICS TIME ON;
GO
-- Compile with a selective value: tiny memory grant
EXEC Lab06.GetOrdersSorted @MinLineTotal = 20000;
GO
-- Reuse with a non-selective value: the grant is too small
EXEC Lab06.GetOrdersSorted @MinLineTotal = 1000;
GO
-- Check memory grant and spills
SELECT
    qs.execution_count,
    qs.last_rows,
    qs.last_logical_reads,
    qs.last_grant_kb,
    qs.last_used_grant_kb,
    qs.last_ideal_grant_kb,
    qs.last_spills,
    qs.total_spills,
    qp.query_plan
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) AS qp
WHERE st.objectid = OBJECT_ID(N'Lab06.GetOrdersSorted')
  AND st.dbid = DB_ID();
GO
