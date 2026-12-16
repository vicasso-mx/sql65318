-- [Escenario 3 · A1] Ejecutar en Sesión A
SET TRANSACTION ISOLATION LEVEL REPEATABLE READ;
BEGIN TRANSACTION;

SELECT ProductID, LocationID, Quantity
FROM Production.ProductInventory
WHERE ProductID = 707;
