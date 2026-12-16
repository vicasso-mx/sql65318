-- [Diagnóstico · almacén de versiones] Ejecutar en Monitor
SELECT DB_NAME(database_id) AS database_name,
       reserved_page_count,
       reserved_space_kb
FROM sys.dm_tran_version_store_space_usage
WHERE database_id = DB_ID(N'AdventureWorks2025');

SELECT RTRIM(counter_name) AS counter_name,
       cntr_value          AS value_kb
FROM sys.dm_os_performance_counters
WHERE object_name LIKE N'%Transactions%'
  AND counter_name = N'Version Store Size (KB)';

SELECT t.session_id,
       s.login_name,
       s.status,
       t.transaction_sequence_num,
       t.elapsed_time_seconds
FROM sys.dm_tran_active_snapshot_database_transactions AS t
INNER JOIN sys.dm_exec_sessions AS s
    ON s.session_id = t.session_id;
