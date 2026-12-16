-- [Paso 1] Reiniciar estadísticas de espera y capturar baseline
-- Clear wait statistics to establish baseline
DBCC SQLPERF('sys.dm_os_wait_stats', CLEAR);
GO
-- Capture current server activity
SELECT
    GETDATE() AS capture_time,
    @@SERVERNAME AS server_name,
    sqlserver_start_time
FROM sys.dm_os_sys_info;
