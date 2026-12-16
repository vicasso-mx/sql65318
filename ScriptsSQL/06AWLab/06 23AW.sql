-- [Paso 16] Limpiar el entorno del laboratorio
USE AdventureWorks2025;
GO
-- 1. Unforce plans of Lab06 queries
DECLARE @query_id BIGINT, @plan_id BIGINT;
DECLARE forced_plans CURSOR LOCAL FAST_FORWARD FOR
    SELECT p.query_id, p.plan_id
    FROM sys.query_store_plan AS p
    INNER JOIN sys.query_store_query AS q
        ON q.query_id = p.query_id
    WHERE p.is_forced_plan = 1
      AND OBJECT_SCHEMA_NAME(q.object_id) = N'Lab06';
OPEN forced_plans;
FETCH NEXT FROM forced_plans INTO @query_id, @plan_id;
WHILE @@FETCH_STATUS = 0
BEGIN
    EXEC sys.sp_query_store_unforce_plan @query_id = @query_id, @plan_id = @plan_id;
    FETCH NEXT FROM forced_plans INTO @query_id, @plan_id;
END;
CLOSE forced_plans;
DEALLOCATE forced_plans;
GO
-- 2. Clear Query Store hints of Lab06 queries
DECLARE @query_id BIGINT;
DECLARE hinted_queries CURSOR LOCAL FAST_FORWARD FOR
    SELECT h.query_id
    FROM sys.query_store_query_hints AS h
    INNER JOIN sys.query_store_query AS q
        ON q.query_id = h.query_id
    WHERE OBJECT_SCHEMA_NAME(q.object_id) = N'Lab06';
OPEN hinted_queries;
FETCH NEXT FROM hinted_queries INTO @query_id;
WHILE @@FETCH_STATUS = 0
BEGIN
    EXEC sys.sp_query_store_clear_hints @query_id = @query_id;
    FETCH NEXT FROM hinted_queries INTO @query_id;
END;
CLOSE hinted_queries;
DEALLOCATE hinted_queries;
GO
-- 3. Drop lab plan guides (before dropping the procedures)
IF EXISTS (SELECT 1 FROM sys.plan_guides WHERE name = N'PG_OrdersByProduct_OptimizeUnknown')
    EXEC sys.sp_control_plan_guide @operation = N'DROP', @name = N'PG_OrdersByProduct_OptimizeUnknown';
GO
-- 4. Drop lab objects
DROP PROCEDURE IF EXISTS Lab06.GetOrdersByProduct;
DROP PROCEDURE IF EXISTS Lab06.GetOrdersByProduct_OptimizeFor;
DROP PROCEDURE IF EXISTS Lab06.GetOrdersByProduct_OptimizeUnknown;
DROP PROCEDURE IF EXISTS Lab06.GetOrdersByProduct_PSP;
DROP PROCEDURE IF EXISTS Lab06.GetOrdersByProduct_Stable;
DROP PROCEDURE IF EXISTS Lab06.GetOrdersSorted;
DROP TABLE IF EXISTS Lab06.OrderLines;
GO
DROP SCHEMA IF EXISTS Lab06;
GO
-- 5. Restore database scoped configurations to their defaults
ALTER DATABASE SCOPED CONFIGURATION SET PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = ON;
ALTER DATABASE SCOPED CONFIGURATION SET ROW_MODE_MEMORY_GRANT_FEEDBACK = ON;
ALTER DATABASE SCOPED CONFIGURATION SET BATCH_MODE_MEMORY_GRANT_FEEDBACK = ON;
ALTER DATABASE SCOPED CONFIGURATION SET BATCH_MODE_ON_ROWSTORE = ON;
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
-- 6. Restore the original values noted in step 1 (only if they were different)
-- ALTER DATABASE AdventureWorks2025 SET COMPATIBILITY_LEVEL = 160;
-- ALTER DATABASE AdventureWorks2025 SET QUERY_STORE CLEAR;
-- ALTER DATABASE AdventureWorks2025 SET QUERY_STORE = OFF;
GO
-- 7. Verify
SELECT
    (SELECT COUNT(*) FROM sys.schemas WHERE name = N'Lab06') AS lab_schema,
    (SELECT COUNT(*) FROM sys.objects WHERE SCHEMA_NAME(schema_id) = N'Lab06') AS lab_objects,
    (SELECT COUNT(*) FROM sys.plan_guides WHERE name LIKE N'PG_OrdersByProduct%') AS lab_plan_guides,
    (SELECT COUNT(*) FROM sys.query_store_plan WHERE is_forced_plan = 1) AS forced_plans,
    (SELECT COUNT(*) FROM sys.query_store_query_hints) AS query_store_hints;

SELECT name, value, is_value_default
FROM sys.database_scoped_configurations
WHERE name IN (N'PARAMETER_SENSITIVE_PLAN_OPTIMIZATION',
               N'ROW_MODE_MEMORY_GRANT_FEEDBACK',
               N'BATCH_MODE_MEMORY_GRANT_FEEDBACK',
               N'BATCH_MODE_ON_ROWSTORE')
ORDER BY name;
GO
