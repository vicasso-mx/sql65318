-- [Escenario 2 · B2] Ejecutar en Sesión B  (provoca el deadlock)
UPDATE Production.ProductInventory
SET ModifiedDate = SYSDATETIME()
WHERE ProductID = 707;

SELECT N'B2: inventario actualizado' AS paso;
