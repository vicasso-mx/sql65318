USE AdventureWorks2022;
GO
-- 1. Quitar forzados y hints de la consulta del laboratorio
DECLARE @query_id bigint, @plan_id bigint;

DECLARE forced CURSOR LOCAL FAST_FORWARD FOR
    SELECT p.query_id, p.plan_id
    FROM sys.query_store_plan AS p
    INNER JOIN sys.query_store_query AS q
        ON q.query_id = p.query_id
    WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
      AND p.is_forced_plan = 1;
OPEN forced;
FETCH NEXT FROM forced INTO @query_id, @plan_id;
WHILE @@FETCH_STATUS = 0
BEGIN
    EXEC sys.sp_query_store_unforce_plan @query_id = @query_id, @plan_id = @plan_id;
    FETCH NEXT FROM forced INTO @query_id, @plan_id;
END;
CLOSE forced;
DEALLOCATE forced;

DECLARE hinted CURSOR LOCAL FAST_FORWARD FOR
    SELECT h.query_id
    FROM sys.query_store_query_hints AS h
    INNER JOIN sys.query_store_query AS q
        ON q.query_id = h.query_id
    WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory');
OPEN hinted;
FETCH NEXT FROM hinted INTO @query_id;
WHILE @@FETCH_STATUS = 0
BEGIN
    EXEC sys.sp_query_store_clear_hints @query_id = @query_id;
    FETCH NEXT FROM hinted INTO @query_id;
END;
CLOSE hinted;
DEALLOCATE hinted;
GO
-- 2. Eliminar los objetos del laboratorio
DROP PROCEDURE IF EXISTS Lab.usp_ProductSalesHistory;
DROP TABLE     IF EXISTS Lab.PlanForcingLog;
DROP SCHEMA    IF EXISTS Lab;
GO
-- 3. Reactivar Parameter Sensitive Plan optimization
ALTER DATABASE SCOPED CONFIGURATION SET PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = ON;
GO
-- 4. Configuración predeterminada de Query Store (SQL Server 2022/2025)
ALTER DATABASE CURRENT SET QUERY_STORE
(
    OPERATION_MODE              = READ_WRITE,
    QUERY_CAPTURE_MODE          = AUTO,
    INTERVAL_LENGTH_MINUTES     = 60,
    DATA_FLUSH_INTERVAL_SECONDS = 900,
    MAX_STORAGE_SIZE_MB         = 1000,
    CLEANUP_POLICY              = (STALE_QUERY_THRESHOLD_DAYS = 30),
    SIZE_BASED_CLEANUP_MODE     = AUTO,
    MAX_PLANS_PER_QUERY         = 200,
    WAIT_STATS_CAPTURE_MODE     = ON
);
GO
-- 5. Verificación final
SELECT (SELECT COUNT(*) FROM sys.objects AS o
        INNER JOIN sys.schemas AS s ON s.schema_id = o.schema_id
        WHERE s.name = N'Lab')                                              AS lab_objects,
       (SELECT COUNT(*) FROM sys.schemas WHERE name = N'Lab')               AS lab_schema,
       (SELECT COUNT(*) FROM sys.query_store_plan WHERE is_forced_plan = 1) AS forced_plans,
       (SELECT CAST(value AS int) FROM sys.database_scoped_configurations
        WHERE name = N'PARAMETER_SENSITIVE_PLAN_OPTIMIZATION')              AS psp_enabled;

SELECT actual_state_desc, query_capture_mode_desc, interval_length_minutes, max_storage_size_mb
FROM sys.database_query_store_options;
GO
