-- [Paso 13] Reiniciar esperas y vaciar el buffer pool
DBCC SQLPERF('sys.dm_os_wait_stats', CLEAR);
GO
USE AdventureWorks2025;
GO
CHECKPOINT;
DBCC DROPCLEANBUFFERS;
GO
