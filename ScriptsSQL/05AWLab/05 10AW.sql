-- [Escenario 1 · A2] Ejecutar en Sesión A
ROLLBACK TRANSACTION;
SELECT @@TRANCOUNT AS open_transactions;
