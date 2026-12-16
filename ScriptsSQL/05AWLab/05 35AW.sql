-- [RCSI · activar] Ejecutar en Monitor
USE master;
ALTER DATABASE AdventureWorks2025 SET READ_COMMITTED_SNAPSHOT ON WITH ROLLBACK IMMEDIATE;

SELECT name, is_read_committed_snapshot_on, snapshot_isolation_state_desc
FROM sys.databases
WHERE name = N'AdventureWorks2025';
