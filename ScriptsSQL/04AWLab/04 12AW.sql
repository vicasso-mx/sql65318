-- [Paso 11] Crear la vista dbo.vwWaitStatsAnalysis
USE AdventureWorks2025;
GO
CREATE OR ALTER VIEW dbo.vwWaitStatsAnalysis
AS
WITH WaitStats AS (
    SELECT
        wait_type,
        wait_time_ms,
        waiting_tasks_count,
        wait_time_ms - signal_wait_time_ms AS resource_wait_ms,
        signal_wait_time_ms AS signal_wait_ms,
        CAST(100.0 * wait_time_ms / NULLIF(SUM(wait_time_ms) OVER(), 0) AS DECIMAL(5,2))
            AS pct_total_waits,
        CASE
            WHEN wait_type LIKE 'PAGEIOLATCH%' THEN 'I/O - Data Page'
            WHEN wait_type LIKE 'WRITELOG%' THEN 'I/O - Transaction Log'
            WHEN wait_type LIKE 'RESOURCE_SEMAPHORE%' THEN 'Memory - Grant Queue'
            WHEN wait_type LIKE 'SOS_SCHEDULER_YIELD%' THEN 'CPU - Scheduler Yield'
            WHEN wait_type IN ('CXPACKET', 'CXCONSUMER') THEN 'CPU - Parallelism'
            WHEN wait_type LIKE 'LCK_%' THEN 'Blocking - Lock'
            WHEN wait_type LIKE 'PAGELATCH%' THEN 'Contention - Page Latch'
            WHEN wait_type LIKE 'ASYNC_NETWORK_IO%' THEN 'Network - Client Delay'
            ELSE 'Other'
        END AS bottleneck_category,
        CASE
            WHEN wait_type LIKE 'PAGEIOLATCH%' THEN 'Check disk latency and I/O subsystem'
            WHEN wait_type LIKE 'WRITELOG%' THEN 'Optimize transaction log disk or reduce transaction size'
            WHEN wait_type LIKE 'RESOURCE_SEMAPHORE%' THEN 'Increase server memory or optimize query memory grants'
            WHEN wait_type LIKE 'SOS_SCHEDULER_YIELD%' THEN 'Reduce CPU usage or add CPU resources'
            WHEN wait_type IN ('CXPACKET', 'CXCONSUMER') THEN 'Adjust MAXDOP or cost threshold for parallelism'
            WHEN wait_type LIKE 'LCK_%' THEN 'Optimize queries to reduce lock duration'
            WHEN wait_type LIKE 'ASYNC_NETWORK_IO%' THEN 'Check client application row consumption'
            ELSE 'Research specific wait type'
        END AS recommendation
    FROM sys.dm_os_wait_stats
    WHERE wait_time_ms > 100
      AND wait_type NOT LIKE N'SLEEP%'
      AND wait_type NOT LIKE N'BROKER%'
      AND wait_type NOT LIKE N'QDS%'
      AND wait_type NOT LIKE N'XE%'
      AND wait_type NOT LIKE N'HADR%'          -- review if Availability Groups are used
      AND wait_type NOT LIKE N'PARALLEL_REDO%'
      AND wait_type NOT LIKE N'PWAIT%'
      AND wait_type NOT LIKE N'SQLTRACE%'
      AND wait_type NOT LIKE N'CLR%'
      AND wait_type NOT LIKE N'FT_IFTS%'
      AND wait_type NOT LIKE N'WAIT_XTP%'
      AND wait_type NOT IN (
          N'SOS_WORK_DISPATCHER', N'DIRTY_PAGE_POLL', N'LAZYWRITER_SLEEP',
          N'LOGMGR_QUEUE', N'CHECKPOINT_QUEUE', N'REQUEST_FOR_DEADLOCK_SEARCH',
          N'RESOURCE_QUEUE', N'SP_SERVER_DIAGNOSTICS_SLEEP',
          N'DISPATCHER_QUEUE_SEMAPHORE', N'ONDEMAND_TASK_QUEUE',
          N'KSOURCE_WAKEUP', N'WAITFOR', N'CHKPT', N'MEMORY_ALLOCATION_EXT',
          N'SERVER_IDLE_CHECK'
      )
)
SELECT
    wait_type,
    bottleneck_category,
    waiting_tasks_count,
    wait_time_ms,
    resource_wait_ms,
    signal_wait_ms,
    pct_total_waits,
    recommendation
FROM WaitStats
WHERE pct_total_waits > 0.1;
GO
-- Test the view
SELECT TOP 15 *
FROM dbo.vwWaitStatsAnalysis
ORDER BY wait_time_ms DESC;
