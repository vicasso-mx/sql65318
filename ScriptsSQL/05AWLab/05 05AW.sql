-- [Escenario 1 · A1] Ejecutar en Sesión A
BEGIN TRANSACTION;

UPDATE Sales.SalesOrderHeader
SET Comment = N'Revisión de crédito en curso'
WHERE SalesOrderID = 43659;

SELECT @@SPID AS spid, @@TRANCOUNT AS open_transactions;
-- NO confirmar todavía: la transacción queda abierta
