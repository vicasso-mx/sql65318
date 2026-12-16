-- [Diagnóstico · dm_tran_locks] Ejecutar en Monitor
USE AdventureWorks2025;
SELECT tl.request_session_id AS session_id,
       tl.resource_type,
       CASE WHEN tl.resource_type = N'OBJECT'
            THEN OBJECT_SCHEMA_NAME(tl.resource_associated_entity_id) + N'.' + OBJECT_NAME(tl.resource_associated_entity_id)
            ELSE OBJECT_SCHEMA_NAME(p.object_id) + N'.' + OBJECT_NAME(p.object_id)
       END                    AS object_name,
       i.name                 AS index_name,
       tl.resource_description,
       tl.request_mode,
       tl.request_status,
       wt.wait_duration_ms,
       wt.blocking_session_id
FROM sys.dm_tran_locks AS tl
LEFT JOIN sys.partitions AS p
    ON p.hobt_id = tl.resource_associated_entity_id
   AND tl.resource_type IN (N'KEY', N'PAGE', N'RID', N'HOBT')
LEFT JOIN sys.indexes AS i
    ON i.object_id = p.object_id
   AND i.index_id  = p.index_id
LEFT JOIN sys.dm_os_waiting_tasks AS wt
    ON wt.resource_address = tl.lock_owner_address
WHERE tl.resource_database_id = DB_ID()
  AND tl.resource_type <> N'DATABASE'
  AND tl.request_session_id <> @@SPID
ORDER BY tl.request_session_id, tl.resource_type, tl.request_status;
