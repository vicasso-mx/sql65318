-- [Paso 11] Crear el procedimiento sin hints y ejecutarlo con distintos productos
USE AdventureWorks2025;
GO
CREATE OR ALTER PROCEDURE Lab06.GetOrdersByProduct_PSP
    @ProductID INT
AS
BEGIN
    SET NOCOUNT ON;

    -- No query hints: let PSP handle it
    SELECT OrderLineID, SalesOrderID, CustomerID, OrderDate, LineTotal, Status
    FROM Lab06.OrderLines
    WHERE ProductID = @ProductID
    ORDER BY OrderDate DESC;
END;
GO
-- Clear cache to start fresh
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
-- Execute multiple times with different parameters
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 897;  -- Small dataset
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 707;  -- Medium dataset
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 870;  -- Large dataset
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 897;  -- Small dataset again
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 870;  -- Large dataset again
GO
