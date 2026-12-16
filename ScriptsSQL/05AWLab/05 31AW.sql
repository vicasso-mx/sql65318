-- [Solución 2 · B2] Ejecutar en Sesión B
UPDATE Production.ProductInventory
SET Quantity = Quantity - 1
WHERE ProductID = 707;

ROLLBACK TRANSACTION;
SELECT N'B2: stock reservado y transacción deshecha' AS paso;
