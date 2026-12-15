USE AdventureWorks2022;
GO
-- Nivel de compatibilidad y si Query Store está activo
SELECT d.name, d.compatibility_level, d.is_query_store_on
FROM sys.databases AS d
WHERE d.database_id = DB_ID();

-- Configuración actual de Query Store
SELECT actual_state_desc, desired_state_desc, readonly_reason,
       query_capture_mode_desc, interval_length_minutes, flush_interval_seconds,
       max_storage_size_mb, current_storage_size_mb, stale_query_threshold_days,
       size_based_cleanup_mode_desc, wait_stats_capture_mode_desc
FROM sys.database_query_store_options;

-- Opciones del optimizador relevantes para el laboratorio
SELECT name, value
FROM sys.database_scoped_configurations
WHERE name IN (N'PARAMETER_SENSITIVE_PLAN_OPTIMIZATION',
               N'PARAMETER_SNIFFING',
               N'OPTIMIZED_PLAN_FORCING');
GO
