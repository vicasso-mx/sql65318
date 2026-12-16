-- [Solución 2 · B1] Ejecutar en Sesión B  (se quedará esperando)
SET TRANSACTION ISOLATION LEVEL REPEATABLE READ;
BEGIN TRANSACTION;

SELECT ProductID, LocationID, Quantity
FROM Production.ProductInventory WITH (UPDLOCK)
WHERE ProductID = 707;
