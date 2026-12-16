USE AdventureWorks2022;
GO
CREATE OR ALTER PROCEDURE Lab.usp_ProductSalesHistory
    @ProductID int
AS
BEGIN
    SET NOCOUNT ON;

    SELECT h.SalesOrderID,
           h.OrderDate,
           h.CustomerID,
           h.TerritoryID,
           d.OrderQty,
           d.UnitPrice,
           d.LineTotal
    FROM Sales.SalesOrderDetail AS d
    INNER JOIN Sales.SalesOrderHeader AS h
        ON h.SalesOrderID = d.SalesOrderID
    WHERE d.ProductID = @ProductID
    ORDER BY h.OrderDate DESC;
END;
GO
SELECT SCHEMA_NAME(o.schema_id) AS schema_name, o.name, o.type_desc, o.create_date
FROM sys.objects AS o
WHERE o.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory');
GO
