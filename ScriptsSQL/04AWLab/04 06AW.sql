-- [Paso 5] Schedulers y porcentaje de signal wait
-- CPU utilization by scheduler
SELECT
    scheduler_id,
    cpu_id,
    status,
    is_online,
    current_tasks_count,
    runnable_tasks_count,
    current_workers_count,
    active_workers_count,
    work_queue_count,
    pending_disk_io_count,
    load_factor,
    yield_count
FROM sys.dm_os_schedulers
WHERE scheduler_id < 255
ORDER BY scheduler_id;
-- Signal wait percentage (should be < 20% for healthy system)
DECLARE @signal_wait_pct DECIMAL(5,2);
SELECT @signal_wait_pct =
    CAST(100.0 * SUM(signal_wait_time_ms) / NULLIF(SUM(wait_time_ms), 0) AS DECIMAL(5,2))
FROM sys.dm_os_wait_stats
WHERE wait_time_ms > 0
  AND wait_type NOT LIKE N'SLEEP%'
  AND wait_type NOT LIKE N'BROKER%'
  AND wait_type NOT LIKE N'QDS%'
  AND wait_type NOT LIKE N'XE%'
  AND wait_type NOT LIKE N'HADR%'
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
  );
SELECT
    @signal_wait_pct AS signal_wait_percentage,
    CASE
        WHEN @signal_wait_pct > 20 THEN 'CPU Pressure Detected'
        WHEN @signal_wait_pct > 10 THEN 'Moderate CPU Usage'
        ELSE 'Healthy CPU State'
    END AS cpu_health_status;
