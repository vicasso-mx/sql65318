-- [Solución 1 · A2] Ejecutar en Sesión A
UPDATE Production.Product
SET ModifiedDate = SYSDATETIME()
WHERE ProductID = 707;

ROLLBACK TRANSACTION;
SELECT N'A2: producto actualizado y transacción deshecha' AS paso;
