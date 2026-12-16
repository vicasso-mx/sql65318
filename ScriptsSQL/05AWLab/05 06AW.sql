-- [Escenario 1 · B1] Ejecutar en Sesión B
BEGIN TRANSACTION;

UPDATE Sales.SalesOrderHeader
SET Comment = N'Dirección de envío corregida'
WHERE SalesOrderID = 43659;

SELECT N'B1 completado' AS resultado;
