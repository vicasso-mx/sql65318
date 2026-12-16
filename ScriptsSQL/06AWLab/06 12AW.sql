-- [Paso 10] Reactivar y verificar el procesamiento inteligente de consultas
USE AdventureWorks2025;
GO
ALTER DATABASE SCOPED CONFIGURATION SET PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = ON;
ALTER DATABASE SCOPED CONFIGURATION SET ROW_MODE_MEMORY_GRANT_FEEDBACK = ON;
ALTER DATABASE SCOPED CONFIGURATION SET BATCH_MODE_MEMORY_GRANT_FEEDBACK = ON;
ALTER DATABASE SCOPED CONFIGURATION SET BATCH_MODE_ON_ROWSTORE = ON;
GO
-- Verify database compatibility level (170 for SQL Server 2025)
SELECT
    name,
    compatibility_level,
    CASE compatibility_level
        WHEN 170 THEN 'SQL Server 2025'
        WHEN 160 THEN 'SQL Server 2022'
        WHEN 150 THEN 'SQL Server 2019'
        ELSE 'Older version'
    END AS version_name
FROM sys.databases
WHERE name = N'AdventureWorks2025';
GO
-- Verify Intelligent Query Processing features are enabled
SELECT
    name,
    value,
    value_for_secondary,
    is_value_default
FROM sys.database_scoped_configurations
WHERE name IN (
    N'BATCH_MODE_ADAPTIVE_JOINS',
    N'BATCH_MODE_MEMORY_GRANT_FEEDBACK',
    N'BATCH_MODE_ON_ROWSTORE',
    N'INTERLEAVED_EXECUTION_TVF',
    N'MEMORY_GRANT_FEEDBACK_PERCENTILE_GRANT',
    N'MEMORY_GRANT_FEEDBACK_PERSISTENCE',
    N'PARAMETER_SENSITIVE_PLAN_OPTIMIZATION',
    N'ROW_MODE_MEMORY_GRANT_FEEDBACK'
)
ORDER BY name;
GO
