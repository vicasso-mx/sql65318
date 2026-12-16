USE AdventureWorks2022;
GO
-- 1. Esquema propio del laboratorio
IF SCHEMA_ID(N'Lab') IS NULL
    EXEC (N'CREATE SCHEMA Lab AUTHORIZATION dbo;');
GO
-- 2. Habilitar Query Store con configuración de laboratorio
ALTER DATABASE CURRENT SET QUERY_STORE = ON;
GO
ALTER DATABASE CURRENT SET QUERY_STORE
(
    OPERATION_MODE              = READ_WRITE,
    QUERY_CAPTURE_MODE          = ALL,
    INTERVAL_LENGTH_MINUTES     = 1,
    DATA_FLUSH_INTERVAL_SECONDS = 60,
    MAX_STORAGE_SIZE_MB         = 1024,
    CLEANUP_POLICY              = (STALE_QUERY_THRESHOLD_DAYS = 30),
    SIZE_BASED_CLEANUP_MODE     = AUTO,
    MAX_PLANS_PER_QUERY         = 200,
    WAIT_STATS_CAPTURE_MODE     = ON
);
GO
-- 3. Empezar con Query Store vacío
ALTER DATABASE CURRENT SET QUERY_STORE CLEAR;
GO
-- 4. Desactivar PSP para reproducir el parameter sniffing clásico
ALTER DATABASE SCOPED CONFIGURATION SET PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = OFF;
GO
-- 5. Vaciar la caché de planes de esta base de datos
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
-- Verificación
SELECT actual_state_desc, query_capture_mode_desc, interval_length_minutes,
       flush_interval_seconds, current_storage_size_mb
FROM sys.database_query_store_options;

SELECT name, value
FROM sys.database_scoped_configurations
WHERE name = N'PARAMETER_SENSITIVE_PLAN_OPTIMIZATION';

SELECT name AS schema_name
FROM sys.schemas
WHERE name = N'Lab';
GO
