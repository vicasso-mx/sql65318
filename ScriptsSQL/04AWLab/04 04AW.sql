-- [Paso 3] Monitorear la carga en curso (ventana 2)
SELECT
    r.session_id,
    r.status,
    r.command,
    r.cpu_time,
    r.logical_reads,
    r.reads,
    r.writes,
    r.wait_type,
    r.wait_time,
    r.last_wait_type,
    r.blocking_session_id
FROM sys.dm_exec_requests AS r
INNER JOIN sys.dm_exec_sessions AS s
    ON s.session_id = r.session_id
WHERE s.is_user_process = 1
    AND r.session_id <> @@SPID
ORDER BY r.cpu_time DESC;
