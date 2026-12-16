-- [Escenario 2 · A2] Ejecutar en Sesión A  (se quedará esperando)
UPDATE Production.Product
SET ModifiedDate = SYSDATETIME()
WHERE ProductID = 707;

SELECT N'A2: producto actualizado' AS paso;
