-- [Escenario 2 · A3] Ejecutar en Sesión A
ROLLBACK TRANSACTION;
SELECT @@TRANCOUNT AS open_transactions;
