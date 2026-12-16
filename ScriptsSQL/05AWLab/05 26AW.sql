-- [Escenario 3 · B2] Ejecutar en Sesión B  (provoca el deadlock)
UPDATE Production.ProductInventory
SET Quantity = Quantity - 1
WHERE ProductID = 707;

SELECT N'B2: stock reservado' AS paso;
