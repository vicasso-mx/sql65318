USE AdventureWorks2022;
GO
ALTER DATABASE CURRENT SET QUERY_STORE
(
    OPERATION_MODE              = READ_WRITE,
    QUERY_CAPTURE_MODE          = CUSTOM,
    QUERY_CAPTURE_POLICY        =
    (
        STALE_CAPTURE_POLICY_THRESHOLD = 24 HOURS,
        EXECUTION_COUNT                = 30,
        TOTAL_COMPILE_CPU_TIME_MS      = 1000,
        TOTAL_EXECUTION_CPU_TIME_MS    = 100
    ),
    INTERVAL_LENGTH_MINUTES     = 60,
    DATA_FLUSH_INTERVAL_SECONDS = 900,
    MAX_STORAGE_SIZE_MB         = 2048,
    CLEANUP_POLICY              = (STALE_QUERY_THRESHOLD_DAYS = 30),
    SIZE_BASED_CLEANUP_MODE     = AUTO,
    MAX_PLANS_PER_QUERY         = 200,
    WAIT_STATS_CAPTURE_MODE     = ON
);
GO
SELECT actual_state_desc,
       query_capture_mode_desc,
       capture_policy_execution_count,
       capture_policy_total_compile_cpu_time_ms,
       capture_policy_total_execution_cpu_time_ms,
       capture_policy_stale_threshold_hours,
       interval_length_minutes,
       max_storage_size_mb
FROM sys.database_query_store_options;

SELECT COUNT(*) AS forced_plans
FROM sys.query_store_plan
WHERE is_forced_plan = 1;
GO
