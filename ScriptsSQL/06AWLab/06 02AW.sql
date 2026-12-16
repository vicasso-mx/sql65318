-- [Paso 2] Preparar AdventureWorks2025: compatibilidad, Query Store, esquema y línea base sin IQP
USE master;
GO
ALTER DATABASE AdventureWorks2025 SET COMPATIBILITY_LEVEL = 170;
GO
-- Enable Query Store with settings optimized for troubleshooting
ALTER DATABASE AdventureWorks2025
SET QUERY_STORE = ON
(
    OPERATION_MODE = READ_WRITE,
    CLEANUP_POLICY = (STALE_QUERY_THRESHOLD_DAYS = 30),
    DATA_FLUSH_INTERVAL_SECONDS = 60,
    INTERVAL_LENGTH_MINUTES = 1,
    MAX_STORAGE_SIZE_MB = 1024,
    QUERY_CAPTURE_MODE = ALL,
    SIZE_BASED_CLEANUP_MODE = AUTO
);
GO
-- Start with an empty Query Store (only lab data from now on)
ALTER DATABASE AdventureWorks2025 SET QUERY_STORE CLEAR;
GO
USE AdventureWorks2025;
GO
IF SCHEMA_ID(N'Lab06') IS NULL
    EXEC (N'CREATE SCHEMA Lab06 AUTHORIZATION dbo;');
GO
-- Baseline without Intelligent Query Processing (re-enabled in step 10)
ALTER DATABASE SCOPED CONFIGURATION SET PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = OFF;
ALTER DATABASE SCOPED CONFIGURATION SET ROW_MODE_MEMORY_GRANT_FEEDBACK = OFF;
ALTER DATABASE SCOPED CONFIGURATION SET BATCH_MODE_MEMORY_GRANT_FEEDBACK = OFF;
ALTER DATABASE SCOPED CONFIGURATION SET BATCH_MODE_ON_ROWSTORE = OFF;
GO
-- Verify
SELECT actual_state_desc,
       readonly_reason,
       current_storage_size_mb,
       query_capture_mode_desc,
       interval_length_minutes
FROM sys.database_query_store_options;

SELECT name, value, is_value_default
FROM sys.database_scoped_configurations
WHERE name IN (N'PARAMETER_SENSITIVE_PLAN_OPTIMIZATION',
               N'ROW_MODE_MEMORY_GRANT_FEEDBACK',
               N'BATCH_MODE_MEMORY_GRANT_FEEDBACK',
               N'BATCH_MODE_ON_ROWSTORE')
ORDER BY name;
