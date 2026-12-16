-- [Paso 12] Generar dos planes candidatos para la misma consulta
USE AdventureWorks2025;
GO
CREATE OR ALTER PROCEDURE Lab06.GetOrdersByProduct_Stable
    @ProductID INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT OrderLineID, SalesOrderID, CustomerID, OrderDate, LineTotal, Status
    FROM Lab06.OrderLines
    WHERE ProductID = @ProductID
    ORDER BY OrderDate DESC
    OPTION (USE HINT ('DISABLE_PARAMETER_SENSITIVE_PLAN_OPTIMIZATION'));
END;
GO
-- Plan A: compiled for a small product (Seek + Key Lookup), then reused for 870
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
EXEC Lab06.GetOrdersByProduct_Stable @ProductID = 897;
EXEC Lab06.GetOrdersByProduct_Stable @ProductID = 870;
GO
-- Plan B: compiled for the large product (Clustered Index Scan), then reused for 897
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
EXEC Lab06.GetOrdersByProduct_Stable @ProductID = 870;
EXEC Lab06.GetOrdersByProduct_Stable @ProductID = 897;
GO
