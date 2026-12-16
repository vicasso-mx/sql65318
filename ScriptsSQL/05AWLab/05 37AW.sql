-- [Limpieza] Ejecutar en Monitor
IF EXISTS (SELECT 1 FROM sys.dm_xe_sessions WHERE name = N'BlockingMonitor')
    ALTER EVENT SESSION [BlockingMonitor] ON SERVER STATE = STOP;
IF EXISTS (SELECT 1 FROM sys.server_event_sessions WHERE name = N'BlockingMonitor')
    DROP EVENT SESSION [BlockingMonitor] ON SERVER;
GO
EXEC sp_configure 'blocked process threshold', 0;
RECONFIGURE;
GO
USE master;
ALTER DATABASE AdventureWorks2025 SET READ_COMMITTED_SNAPSHOT OFF WITH ROLLBACK IMMEDIATE;
GO
-- Verificación de configuración
SELECT (SELECT COUNT(*) FROM sys.server_event_sessions WHERE name = N'BlockingMonitor') AS xe_session_exists,
       (SELECT CAST(value_in_use AS int) FROM sys.configurations
        WHERE name = N'blocked process threshold (s)')                                  AS blocked_process_threshold,
       (SELECT CAST(is_read_committed_snapshot_on AS int) FROM sys.databases
        WHERE name = N'AdventureWorks2025')                                              AS rcsi;
GO
-- Verificación de datos: compare con la foto inicial del procedimiento 1
USE AdventureWorks2025;
SELECT SalesOrderID, Comment, RevisionNumber, ModifiedDate
FROM Sales.SalesOrderHeader
WHERE SalesOrderID IN (43659, 43660);

SELECT ProductID, Name, ListPrice, ModifiedDate
FROM Production.Product
WHERE ProductID = 707;

SELECT ProductID, LocationID, Quantity, ModifiedDate
FROM Production.ProductInventory
WHERE ProductID = 707
ORDER BY LocationID;
