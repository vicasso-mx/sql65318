-- [Paso 4] Top de esperas sin esperas benignas
-- Top wait types excluding benign waits
WITH WaitStats AS (
    SELECT
        wait_type,
        wait_time_ms,
        waiting_tasks_count,
        wait_time_ms - signal_wait_time_ms AS resource_wait_ms,
        signal_wait_time_ms AS signal_wait_ms,
        CAST(100.0 * wait_time_ms / SUM(wait_time_ms) OVER() AS DECIMAL(5,2))
            AS pct_total_waits
    FROM sys.dm_os_wait_stats
    WHERE wait_time_ms > 0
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
SELECT TOP 15
    wait_type,
    waiting_tasks_count,
    wait_time_ms,
    resource_wait_ms,
    signal_wait_ms,
    pct_total_waits,
    CASE
        WHEN wait_type LIKE 'PAGEIOLATCH%' THEN 'I/O Bottleneck'
        WHEN wait_type LIKE 'WRITELOG%' THEN 'Transaction Log I/O'
        WHEN wait_type LIKE 'RESOURCE_SEMAPHORE%' THEN 'Memory Grant Wait'
        WHEN wait_type LIKE 'SOS_SCHEDULER_YIELD%' THEN 'CPU Pressure'
        WHEN wait_type LIKE 'CXPACKET%' OR wait_type LIKE 'CXCONSUMER%' THEN 'Parallelism'
        WHEN wait_type LIKE 'LCK_%' THEN 'Locking'
        WHEN wait_type LIKE 'PAGELATCH%' THEN 'Memory/TempDB Contention'
        ELSE 'Other'
    END AS bottleneck_category
FROM WaitStats
ORDER BY wait_time_ms DESC;
