-- [Paso 4] Crear el procedimiento Lab06.GetOrdersByProduct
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
    ORDER BY OrderDate DESC;
END;
GO
SELECT OBJECT_ID(N'Lab06.GetOrdersByProduct') AS procedure_object_id;
