-- [Solución 2 · A2] Ejecutar en Sesión A
UPDATE Production.ProductInventory
SET Quantity = Quantity - 1
WHERE ProductID = 707;

ROLLBACK TRANSACTION;
SELECT N'A2: stock reservado y transacción deshecha' AS paso;
