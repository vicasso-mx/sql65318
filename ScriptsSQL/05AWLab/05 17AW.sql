-- [Diagnóstico · grafo de deadlock] Ejecutar en Monitor
SELECT f.timestamp_utc AS event_time_utc,
       x.event_xml.value('(event/data[@name="xml_report"]/value/deadlock/victim-list/victimProcess/@id)[1]', 'nvarchar(50)') AS victim_process,
       x.event_xml.query('(event/data[@name="xml_report"]/value/deadlock)[1]') AS deadlock_graph
FROM sys.fn_xe_file_target_read_file(N'BlockingMonitor*.xel', NULL, NULL, NULL) AS f
CROSS APPLY (SELECT CAST(f.event_data AS xml)) AS x(event_xml)
WHERE f.object_name = N'xml_deadlock_report'
ORDER BY f.timestamp_utc DESC;
