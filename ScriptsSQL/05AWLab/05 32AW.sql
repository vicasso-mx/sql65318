-- [Aislamiento · A1] Ejecutar en Sesión A
BEGIN TRANSACTION;

UPDATE Sales.SalesOrderHeader
SET Comment = N'Pedido en revisión'
WHERE SalesOrderID = 43660;

SELECT N'A1: pedido 43660 modificado sin confirmar' AS paso;
