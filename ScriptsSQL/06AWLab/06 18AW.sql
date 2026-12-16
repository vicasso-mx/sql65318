-- [Paso 13] Ejecutar varias veces para activar el memory grant feedback
USE AdventureWorks2025;
GO
-- Clear cache
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
-- Compile with a selective value: tiny memory grant
EXEC Lab06.GetOrdersSorted @MinLineTotal = 20000;
GO
-- Execute 4 times with a non-selective value and log each execution
DECLARE @log TABLE
(
    execution_no        INT,
    last_grant_kb       BIGINT,
    last_used_grant_kb  BIGINT,
    last_ideal_grant_kb BIGINT,
    last_spills         BIGINT,
    last_elapsed_ms     DECIMAL(12,1)
);
DECLARE @i INT = 1;

WHILE @i <= 4
BEGIN
    EXEC Lab06.GetOrdersSorted @MinLineTotal = 1000;

    INSERT INTO @log
    SELECT @i,
           qs.last_grant_kb,
           qs.last_used_grant_kb,
           qs.last_ideal_grant_kb,
           qs.last_spills,
           qs.last_elapsed_time / 1000.0
    FROM sys.dm_exec_query_stats AS qs
    CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
    WHERE st.objectid = OBJECT_ID(N'Lab06.GetOrdersSorted')
      AND st.dbid = DB_ID();

    SET @i += 1;
END;

SELECT * FROM @log ORDER BY execution_no;
GO
