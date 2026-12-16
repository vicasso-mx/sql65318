-- [Escenario 3 · A2] Ejecutar en Sesión A  (se quedará esperando)
UPDATE Production.ProductInventory
SET Quantity = Quantity - 1
WHERE ProductID = 707;

SELECT N'A2: stock reservado' AS paso;
