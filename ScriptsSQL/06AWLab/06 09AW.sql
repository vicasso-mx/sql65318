-- [Paso 8] Aplicar OPTIMIZE FOR (valor concreto y UNKNOWN)
USE AdventureWorks2025;
GO
CREATE OR ALTER PROCEDURE Lab06.GetOrdersByProduct_OptimizeFor
    @ProductID INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT OrderLineID, SalesOrderID, CustomerID, OrderDate, LineTotal, Status
    FROM Lab06.OrderLines
    WHERE ProductID = @ProductID
    ORDER BY OrderDate DESC
    OPTION (OPTIMIZE FOR (@ProductID = 870));
END;
GO
CREATE OR ALTER PROCEDURE Lab06.GetOrdersByProduct_OptimizeUnknown
    @ProductID INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT OrderLineID, SalesOrderID, CustomerID, OrderDate, LineTotal, Status
    FROM Lab06.OrderLines
    WHERE ProductID = @ProductID
    ORDER BY OrderDate DESC
    OPTION (OPTIMIZE FOR (@ProductID UNKNOWN));
END;
GO
-- Clear cache
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
-- Small value first on purpose
EXEC Lab06.GetOrdersByProduct_OptimizeFor @ProductID = 897;
EXEC Lab06.GetOrdersByProduct_OptimizeFor @ProductID = 870;
GO
EXEC Lab06.GetOrdersByProduct_OptimizeUnknown @ProductID = 897;
EXEC Lab06.GetOrdersByProduct_OptimizeUnknown @ProductID = 870;
GO
-- Compare cached plans
SELECT
    OBJECT_NAME(st.objectid, st.dbid) AS procedure_name,
    qs.execution_count,
    qs.min_logical_reads,
    qs.max_logical_reads,
    qs.max_spills,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:ParameterList/p:ColumnReference/@ParameterCompiledValue)[1]', 'varchar(20)') AS compiled_value,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:StmtSimple/@StatementEstRows)[1]', 'float') AS estimated_rows,
    qp.query_plan
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) AS qp
WHERE st.objectid IN (OBJECT_ID(N'Lab06.GetOrdersByProduct_OptimizeFor'),
                      OBJECT_ID(N'Lab06.GetOrdersByProduct_OptimizeUnknown'))
  AND st.dbid = DB_ID()
ORDER BY procedure_name;
GO
