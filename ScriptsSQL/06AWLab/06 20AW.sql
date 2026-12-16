-- [Paso 14] Crear una guía de plan con OPTIMIZE FOR UNKNOWN
USE AdventureWorks2025;
GO
-- Extract the exact statement text from the procedure definition
DECLARE @def   NVARCHAR(MAX) = OBJECT_DEFINITION(OBJECT_ID(N'Lab06.GetOrdersByProduct_PSP'));
DECLARE @start INT = CHARINDEX(N'SELECT', @def);
DECLARE @stmt  NVARCHAR(MAX) = SUBSTRING(@def, @start, CHARINDEX(N';', @def, @start) - @start);

SELECT @stmt AS statement_for_plan_guide;

IF EXISTS (SELECT 1 FROM sys.plan_guides WHERE name = N'PG_OrdersByProduct_OptimizeUnknown')
    EXEC sys.sp_control_plan_guide @operation = N'DROP', @name = N'PG_OrdersByProduct_OptimizeUnknown';

-- Create a plan guide with OPTIMIZE FOR UNKNOWN
EXEC sys.sp_create_plan_guide
    @name = N'PG_OrdersByProduct_OptimizeUnknown',
    @stmt = @stmt,
    @type = N'OBJECT',
    @module_or_batch = N'Lab06.GetOrdersByProduct_PSP',
    @params = NULL,
    @hints = N'OPTION (OPTIMIZE FOR (@ProductID UNKNOWN))';
GO
-- Verify plan guide creation
SELECT plan_guide_id, name, create_date, is_disabled, scope_type_desc, hints
FROM sys.plan_guides
WHERE name = N'PG_OrdersByProduct_OptimizeUnknown';
GO
-- Test with plan guide active
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 870;
GO
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 897;
GO
-- Verify plan guide was used
SELECT
    qs.execution_count,
    qs.total_logical_reads / qs.execution_count AS avg_logical_reads,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:StmtSimple/@PlanGuideName)[1]', 'sysname') AS plan_guide_name,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:StmtSimple/@StatementEstRows)[1]', 'float') AS estimated_rows,
    qp.query_plan
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) AS qp
WHERE st.objectid = OBJECT_ID(N'Lab06.GetOrdersByProduct_PSP')
  AND st.dbid = DB_ID();
GO
-- Clean up plan guide
EXEC sys.sp_control_plan_guide @operation = N'DROP', @name = N'PG_OrdersByProduct_OptimizeUnknown';
GO
