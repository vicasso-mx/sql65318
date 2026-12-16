-- [Escenario 2 · A1] Ejecutar en Sesión A
BEGIN TRANSACTION;

UPDATE Production.ProductInventory
SET Quantity = Quantity + 10,
    ModifiedDate = SYSDATETIME()
WHERE ProductID = 707;

SELECT N'A1: inventario del producto 707 bloqueado' AS paso;
