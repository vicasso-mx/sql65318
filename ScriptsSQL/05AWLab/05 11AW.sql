-- [Escenario 1 · B2] Ejecutar en Sesión B
ROLLBACK TRANSACTION;
SELECT @@TRANCOUNT AS open_transactions;
