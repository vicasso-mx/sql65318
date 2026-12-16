-- [Foto inicial] Ejecutar en Monitor
USE AdventureWorks2025;
SELECT SalesOrderID, Comment, RevisionNumber, ModifiedDate
FROM Sales.SalesOrderHeader
WHERE SalesOrderID IN (43659, 43660);

SELECT ProductID, Name, ListPrice, ModifiedDate
FROM Production.Product
WHERE ProductID = 707;

SELECT pi.ProductID, pi.LocationID, l.Name AS LocationName, pi.Quantity, pi.ModifiedDate
FROM Production.ProductInventory AS pi
INNER JOIN Production.Location AS l
    ON l.LocationID = pi.LocationID
WHERE pi.ProductID = 707
ORDER BY pi.LocationID;

SELECT COUNT(*) AS triggers_on_production_tables
FROM sys.triggers
WHERE parent_id IN (OBJECT_ID(N'Production.Product'), OBJECT_ID(N'Production.ProductInventory'));
