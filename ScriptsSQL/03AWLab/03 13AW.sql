USE AdventureWorks2022;
GO
-- 1. Tabla de bitácora
IF OBJECT_ID(N'Lab.PlanForcingLog', N'U') IS NULL
CREATE TABLE Lab.PlanForcingLog
(
    LogID                 int IDENTITY(1,1) CONSTRAINT PK_PlanForcingLog PRIMARY KEY,
    ObjectName            sysname        NOT NULL,
    QueryID               bigint         NOT NULL,
    ForcedPlanID          bigint         NOT NULL,
    RegressedPlanID       bigint         NULL,
    ForcedPlanMaxReads    decimal(18,0)  NULL,
    RegressedPlanMaxReads decimal(18,0)  NULL,
    ImprovementPct        decimal(5,2)   NULL,
    Reason                nvarchar(500)  NOT NULL,
    ForcedDate            datetime2(0)   NOT NULL CONSTRAINT DF_PlanForcingLog_ForcedDate DEFAULT (SYSDATETIME()),
    ForcedBy              sysname        NOT NULL CONSTRAINT DF_PlanForcingLog_ForcedBy   DEFAULT (SUSER_SNAME())
);
GO
-- 2. Registrar la decisión con métricas reales de Query Store
INSERT INTO Lab.PlanForcingLog
    (ObjectName, QueryID, ForcedPlanID, RegressedPlanID,
     ForcedPlanMaxReads, RegressedPlanMaxReads, ImprovementPct, Reason)
SELECT N'Lab.usp_ProductSalesHistory',
       fp.query_id,
       fp.plan_id,
       rp.plan_id,
       fs.max_reads,
       rp.max_reads,
       CAST(100.0 * (rp.max_reads - fs.max_reads) / NULLIF(rp.max_reads, 0) AS decimal(5,2)),
       N'Parameter sniffing: tras recompilar con ProductID de bajo volumen (897), el plan '
     + N'Index Seek + Key Lookup se reutilizaba para productos de alto volumen (870). '
     + N'Se fuerza el plan Clustered Index Scan + Join por su costo acotado para cualquier producto.'
FROM sys.query_store_plan AS fp
INNER JOIN sys.query_store_query AS q
    ON q.query_id = fp.query_id
CROSS APPLY
(
    SELECT CAST(MAX(rs.max_logical_io_reads) AS decimal(18,0)) AS max_reads
    FROM sys.query_store_runtime_stats AS rs
    WHERE rs.plan_id = fp.plan_id
) AS fs
CROSS APPLY
(
    SELECT TOP (1) p2.plan_id,
           CAST(MAX(rs2.max_logical_io_reads) AS decimal(18,0)) AS max_reads
    FROM sys.query_store_plan AS p2
    INNER JOIN sys.query_store_runtime_stats AS rs2
        ON rs2.plan_id = p2.plan_id
    WHERE p2.query_id = fp.query_id
      AND p2.is_forced_plan = 0
    GROUP BY p2.plan_id
    ORDER BY max_reads DESC
) AS rp
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
  AND fp.is_forced_plan = 1;
GO
-- 3. Auditoría: bitácora + estado actual del forzado
SELECT l.LogID,
       l.ObjectName,
       l.QueryID,
       l.ForcedPlanID,
       l.RegressedPlanID,
       l.ForcedPlanMaxReads,
       l.RegressedPlanMaxReads,
       l.ImprovementPct,
       l.ForcedBy,
       l.ForcedDate,
       p.is_forced_plan,
       p.force_failure_count,
       p.last_force_failure_reason_desc,
       ISNULL(x.executions_since_logged, 0) AS executions_since_logged,
       l.Reason
FROM Lab.PlanForcingLog AS l
INNER JOIN sys.query_store_plan AS p
    ON p.plan_id = l.ForcedPlanID
OUTER APPLY
(
    SELECT SUM(rs.count_executions) AS executions_since_logged
    FROM sys.query_store_runtime_stats AS rs
    WHERE rs.plan_id = l.ForcedPlanID
      AND rs.last_execution_time >= l.ForcedDate
) AS x
ORDER BY l.ForcedDate DESC;
GO
