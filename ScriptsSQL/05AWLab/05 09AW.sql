-- [Diagnóstico · blocked process report] Ejecutar en Monitor
SELECT f.timestamp_utc AS event_time_utc,
       x.event_xml.value('(event/data[@name="duration"]/value)[1]', 'bigint') / 1000 AS blocked_ms,
       x.event_xml.value('(event/data[@name="blocked_process"]/value/blocked-process-report/blocked-process/process/@spid)[1]', 'int')          AS blocked_spid,
       x.event_xml.value('(event/data[@name="blocked_process"]/value/blocked-process-report/blocking-process/process/@spid)[1]', 'int')         AS blocking_spid,
       x.event_xml.value('(event/data[@name="lock_mode"]/text)[1]', 'nvarchar(10)')                                                              AS lock_mode,
       x.event_xml.value('(event/data[@name="blocked_process"]/value/blocked-process-report/blocked-process/process/@waitresource)[1]', 'nvarchar(200)') AS wait_resource,
       x.event_xml.value('(event/data[@name="blocked_process"]/value/blocked-process-report/blocked-process/process/inputbuf)[1]', 'nvarchar(max)')  AS blocked_sql,
       x.event_xml.value('(event/data[@name="blocked_process"]/value/blocked-process-report/blocking-process/process/inputbuf)[1]', 'nvarchar(max)') AS blocking_sql,
       x.event_xml.query('(event/data[@name="blocked_process"]/value/blocked-process-report)[1]') AS report_xml
FROM sys.fn_xe_file_target_read_file(N'BlockingMonitor*.xel', NULL, NULL, NULL) AS f
CROSS APPLY (SELECT CAST(f.event_data AS xml)) AS x(event_xml)
WHERE f.object_name = N'blocked_process_report'
ORDER BY f.timestamp_utc DESC;
