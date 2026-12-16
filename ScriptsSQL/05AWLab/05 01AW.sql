-- [Reinicio] Ejecutar en Sesión A y en Sesión B
USE AdventureWorks2025;
IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
SET DEADLOCK_PRIORITY NORMAL;
SET LOCK_TIMEOUT -1;
SELECT @@SPID AS spid,
       @@TRANCOUNT AS open_transactions,
       (SELECT transaction_isolation_level
        FROM sys.dm_exec_sessions
        WHERE session_id = @@SPID) AS isolation_level;
