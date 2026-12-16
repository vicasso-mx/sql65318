-- [XE] Ejecutar en Monitor
IF EXISTS (SELECT 1 FROM sys.server_event_sessions WHERE name = N'BlockingMonitor')
    DROP EVENT SESSION [BlockingMonitor] ON SERVER;
GO
CREATE EVENT SESSION [BlockingMonitor] ON SERVER
ADD EVENT sqlserver.blocked_process_report,
ADD EVENT sqlserver.xml_deadlock_report
ADD TARGET package0.event_file
(
    SET filename           = N'BlockingMonitor.xel',
        max_file_size      = 50,
        max_rollover_files = 5
)
WITH
(
    MAX_MEMORY            = 4096 KB,
    EVENT_RETENTION_MODE  = ALLOW_SINGLE_EVENT_LOSS,
    MAX_DISPATCH_LATENCY  = 5 SECONDS,
    STARTUP_STATE         = OFF
);
GO
ALTER EVENT SESSION [BlockingMonitor] ON SERVER STATE = START;
GO
SELECT s.name        AS session_name,
       s.create_time AS started,
       f.file_name
FROM sys.dm_xe_sessions AS s
INNER JOIN sys.dm_xe_session_targets AS t
    ON t.event_session_address = s.address
CROSS APPLY
(
    SELECT CAST(t.target_data AS xml).value('(EventFileTarget/File/@name)[1]', 'nvarchar(260)')
) AS f(file_name)
WHERE s.name = N'BlockingMonitor'
  AND t.target_name = N'event_file';
GO
