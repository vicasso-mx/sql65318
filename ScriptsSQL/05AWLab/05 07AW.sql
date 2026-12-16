-- [Diagnóstico · cadena de bloqueo] Ejecutar en Monitor
SELECT r.session_id                    AS blocked_session_id,
       r.blocking_session_id,
       r.wait_type,
       CAST(r.wait_time / 1000.0 AS decimal(10,1)) AS wait_s,
       r.wait_resource,
       DB_NAME(r.database_id)          AS database_name,
       bs.status                       AS blocking_status,
       bs.open_transaction_count       AS blocking_open_tran,
       bt.text                         AS blocked_sql,
       bkt.text                        AS blocking_last_sql
FROM sys.dm_exec_requests AS r
CROSS APPLY sys.dm_exec_sql_text(r.sql_handle) AS bt
INNER JOIN sys.dm_exec_sessions AS bs
    ON bs.session_id = r.blocking_session_id
LEFT JOIN sys.dm_exec_connections AS bc
    ON bc.session_id = r.blocking_session_id
OUTER APPLY sys.dm_exec_sql_text(bc.most_recent_sql_handle) AS bkt
WHERE r.blocking_session_id <> 0
ORDER BY r.wait_time DESC;

-- Head blocker: bloquea a otros y no está bloqueado
SELECT s.session_id AS head_blocker,
       s.status,
       s.open_transaction_count,
       s.login_name,
       s.program_name,
       DATEDIFF(SECOND, s.last_request_end_time, SYSDATETIME()) AS idle_s
FROM sys.dm_exec_sessions AS s
WHERE EXISTS (SELECT 1 FROM sys.dm_exec_requests AS r
              WHERE r.blocking_session_id = s.session_id)
  AND NOT EXISTS (SELECT 1 FROM sys.dm_exec_requests AS r2
                  WHERE r2.session_id = s.session_id
                    AND r2.blocking_session_id <> 0);
