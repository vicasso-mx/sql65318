-- [Paso 9] Provocar una concesión de memoria excesiva
USE AdventureWorks2025;
GO
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
-- Compile with a non-selective value: large memory grant
EXEC Lab06.GetOrdersSorted @MinLineTotal = 1000;
GO
-- Reuse with a selective value: most of the grant is wasted
EXEC Lab06.GetOrdersSorted @MinLineTotal = 20000;
GO
SELECT
    qs.execution_count,
    qs.last_rows,
    qs.last_grant_kb,
    qs.last_used_grant_kb,
    qs.last_ideal_grant_kb,
    qs.last_spills,
    qp.query_plan
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) AS qp
WHERE st.objectid = OBJECT_ID(N'Lab06.GetOrdersSorted')
  AND st.dbid = DB_ID();
GO
