-- [Solución 1 · B1] Ejecutar en Sesión B  (se quedará esperando)
BEGIN TRANSACTION;

UPDATE Production.ProductInventory
SET ModifiedDate = SYSDATETIME()
WHERE ProductID = 707;

UPDATE Production.Product
SET ListPrice = ListPrice * 1.05,
    ModifiedDate = SYSDATETIME()
WHERE ProductID = 707;

SELECT N'B1: inventario y precio actualizados' AS paso;
