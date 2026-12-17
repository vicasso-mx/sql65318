# Laboratorio 4. Diagnóstico de cuellos de botella con estadísticas de espera

**Objetivo.** Usar vistas de administración dinámica (DMV) para recopilar e interpretar estadísticas de espera, identificar cuellos de botella de CPU, E/S y memoria, y aplicar soluciones específicas para resolver problemas de rendimiento en SQL Server 2025.

**Tiempo estimado.** 45 minutos.

**Plataforma.** Portal de Azure con una VM de Windows Server que ejecuta SQL Server 2025 y SSMS 22.

## Requisitos previos

- Acceso al portal de Azure con una suscripción activa.
- VM `65318-SQL-SRV` en ejecución y accesible mediante RDP.
- SQL Server 2025 instalado y permisos de `sysadmin` en la instancia.
- SSMS 22 instalado y configurado.
- Base de datos de ejemplo `AdventureWorks2025` restaurada.

> **Importante.** Este laboratorio limpia estadísticas de la instancia (`DBCC SQLPERF ... CLEAR`) y vacía el buffer pool (`DBCC DROPCLEANBUFFERS`). Ambas operaciones son apropiadas en un entorno de laboratorio, pero **no deben ejecutarse en producción**.

## Cómo leer las fichas

Antes de cada bloque SQL hay una ficha breve:

> **Qué hace:** acción del script.
> **Qué leer en el resultado:** columnas o mensajes relevantes.
> **Por qué:** motivo del paso y, cuando aplica, por qué se usa `JOIN`, `CROSS APPLY` u `OUTER APPLY`.

Cada bloque empieza con un comentario `-- [Paso N] …` que coincide con el script de la carpeta `ScriptsSQL` (`04 XXAW.sql`).

## Procedimientos

### 1. Conectarse a la VM y establecer un baseline de las estadísticas de espera

1. Abra el portal de Azure y vaya a **Virtual machines**.
2. Localice y seleccione `65318-SQL-SRV`.
3. Haga clic en **Connect > Connect via RDP**.
4. Descargue y abra el archivo RDP. Inicie sesión con las credenciales de la VM.
5. Abra SQL Server Management Studio 22.
6. Conéctese a la instancia local mediante **Windows Authentication**.
7. Abra una ventana de consulta nueva y ejecute la siguiente consulta para capturar el estado actual de las estadísticas de espera.

   > **Qué hace:** reinicia los contadores acumulados de `sys.dm_os_wait_stats` y muestra la hora, el nombre del servidor y la hora de inicio del servicio.
   >
   > **Qué leer en el resultado:**
   > - `capture_time`: momento en que empieza la medición (el baseline).
   > - `server_name`: confirma que está en la instancia correcta.
   > - `sqlserver_start_time`: desde cuándo acumulan las DMV que no se reinician, como `sys.dm_io_virtual_file_stats`.
   >
   > **Por qué:** las esperas se acumulan desde el inicio del servicio. Si se ponen a cero, lo que se mida después corresponde solo a la carga del laboratorio.

   ```sql
   -- [Paso 1] Reiniciar estadísticas de espera y capturar baseline
   -- Clear wait statistics to establish baseline
   DBCC SQLPERF('sys.dm_os_wait_stats', CLEAR);
   GO
   -- Capture current server activity
   SELECT
       GETDATE() AS capture_time,
       @@SERVERNAME AS server_name,
       sqlserver_start_time
   FROM sys.dm_os_sys_info;
   ```

> **Nota.** `DBCC SQLPERF('sys.dm_os_wait_stats', CLEAR)` reinicia las estadísticas de espera de **toda la instancia**, no solo de una base de datos. En producción es preferible guardar dos instantáneas de `sys.dm_os_wait_stats` y calcular la diferencia entre ellas.

**Resultado esperado**

```text
Query executes successfully. Result shows current timestamp, server name '65318-SQL-
SRV', and SQL Server start time. Wait statistics are now cleared and baseline is
established.
```

**Verificación.** Compruebe que `capture_time` corresponde a la fecha y hora actuales y que `server_name` coincide con `65318-SQL-SRV`. Revise que no aparezcan errores en la pestaña **Messages**.

### 2. Crear un script de carga de trabajo que genere estadísticas de espera medibles

1. En SSMS, abra una ventana con **New Query**.
2. Copie y pegue el siguiente script. Crea un procedimiento almacenado que simula la carga de un informe de promociones y genera presión de CPU, E/S y memoria.

   El procedimiento ejecuta dos tareas en bucle:

   - **Informe de promociones (cada iteración).** Calcula líneas, pedidos e ingresos de una oferta (`SpecialOfferID`) elegida al azar. `Sales.SalesOrderDetail` no tiene índice por `SpecialOfferID`, así que cada ejecución recorre la tabla completa. Ese trabajo repetido genera presión de CPU y es un problema real que se corrige en el procedimiento 12.
   - **Ordenamiento completo (cada 5 segundos).** Numera todas las líneas por `ModifiedDate`. Requiere un sort con concesión de memoria y una lectura completa de la tabla.

   Los resultados se asignan a variables, de modo que **no se envían filas al cliente**. Si se enviaran, la espera dominante sería `ASYNC_NETWORK_IO` (SSMS dibujando la cuadrícula) y ocultaría los cuellos de botella reales. Al terminar, el procedimiento devuelve una sola fila con el número de iteraciones completadas, la métrica de rendimiento que se compara en el procedimiento 13.

   > **Qué hace:** crea (o reemplaza) el procedimiento `dbo.GenerateResourcePressure`, que repite el informe de promociones durante `@DurationSeconds` segundos y cada 5 segundos ordena toda la tabla.
   >
   > **Qué leer en el resultado:** solo el mensaje `Commands completed successfully.`. El procedimiento todavía no se ejecuta.
   >
   > **Por qué `CREATE OR ALTER`:** el script se puede volver a ejecutar sin error si el procedimiento ya existe. Se crea en `AdventureWorks2025` porque consulta sus tablas y se elimina en el procedimiento 15.

   ```sql
   -- [Paso 2] Crear el procedimiento de carga dbo.GenerateResourcePressure
   USE AdventureWorks2025;
   GO
   CREATE OR ALTER PROCEDURE dbo.GenerateResourcePressure
       @DurationSeconds INT = 60
   AS
   BEGIN
       SET NOCOUNT ON;

       DECLARE @EndTime    DATETIME2(3) = DATEADD(SECOND, @DurationSeconds, SYSDATETIME()),
               @NextSort   DATETIME2(3) = SYSDATETIME(),
               @Iterations INT = 0,
               @OfferID    INT,
               @Lines      INT,
               @Orders     INT,
               @Revenue    MONEY,
               @RowNum     BIGINT;

       WHILE SYSDATETIME() < @EndTime
       BEGIN
           -- Promotion report: no index on SpecialOfferID (CPU + logical reads)
           SET @OfferID = 2 + ABS(CHECKSUM(NEWID())) % 15;   -- offers 2 to 16

           SELECT
               @Lines   = COUNT(*),
               @Orders  = COUNT(DISTINCT d.SalesOrderID),
               @Revenue = SUM(d.OrderQty * d.UnitPrice * (1 - d.UnitPriceDiscount))
           FROM Sales.SalesOrderDetail AS d
           WHERE d.SpecialOfferID = @OfferID;

           -- Every 5 seconds: full sort by ModifiedDate (memory grant + full read)
           IF SYSDATETIME() >= @NextSort
           BEGIN
               SELECT @RowNum = MAX(x.rn)
               FROM (
                   SELECT ROW_NUMBER() OVER (ORDER BY d.ModifiedDate, d.SalesOrderDetailID) AS rn
                   FROM Sales.SalesOrderDetail AS d
               ) AS x;

               SET @NextSort = DATEADD(SECOND, 5, SYSDATETIME());
           END;

           SET @Iterations += 1;
       END;

       SELECT
           @Iterations      AS iterations,
           @DurationSeconds AS duration_s,
           CAST(1.0 * @Iterations / NULLIF(@DurationSeconds, 0) AS DECIMAL(10,2)) AS iterations_per_sec;
   END;
   GO
   ```

3. Presione **F5** para ejecutar el script.

**Resultado esperado**

```text
Message displays: 'Commands completed successfully.' The stored procedure
dbo.GenerateResourcePressure is created in AdventureWorks2025 database.
```

**Verificación.** En **Object Explorer**, expanda **AdventureWorks2025 > Programmability > Stored Procedures**. Compruebe que `dbo.GenerateResourcePressure` aparece en la lista.

### 3. Ejecutar la carga de trabajo y monitorearla en otra sesión

1. Mantenga abierta la ventana de consulta actual.
2. Abra una segunda ventana con **New Query**. Úsela para el monitoreo.
3. En la primera ventana, vacíe el buffer pool y ejecute el procedimiento. Vaciar el buffer pool obliga a leer las páginas desde disco, lo que genera esperas de E/S reales (`PAGEIOLATCH_SH`). `CHECKPOINT` escribe antes las páginas modificadas para que `DROPCLEANBUFFERS` pueda descartarlas. **Solo para laboratorio.**

   > **Qué hace:** escribe a disco las páginas modificadas, vacía la caché de datos y ejecuta la carga durante 60 segundos.
   >
   > **Qué leer en el resultado:** al terminar, una fila con `iterations` (informes completados), `duration_s` e `iterations_per_sec`. **Anote `iterations_per_sec`**: es la referencia antes de la mejora.
   >
   > **Por qué:** con la caché vacía, las primeras lecturas van a disco y generan esperas `PAGEIOLATCH_SH` reales. La misma preparación se repite en el procedimiento 13 para que la comparación sea justa.

   ```sql
   -- [Paso 3] Vaciar el buffer pool y ejecutar la carga (ventana 1)
   USE AdventureWorks2025;
   GO
   CHECKPOINT;
   DBCC DROPCLEANBUFFERS;
   GO
   EXEC dbo.GenerateResourcePressure @DurationSeconds = 60;
   ```

4. Cambie de inmediato a la segunda ventana de consulta.
5. Ejecute la consulta de monitoreo para observar las solicitudes activas. La unión con `sys.dm_exec_sessions` filtra por `is_user_process = 1`, que identifica de forma fiable las sesiones de usuario. El antiguo criterio `session_id > 50` ya no es válido.

   > **Qué hace:** lista las solicitudes de usuario que se están ejecutando, excepto la propia ventana de monitoreo, ordenadas por CPU consumida.
   >
   > **Qué leer en el resultado:**
   > - `status`: `running` (en CPU), `runnable` (lista, esperando CPU) o `suspended` (esperando un recurso).
   > - `cpu_time`, `logical_reads`, `reads`: trabajo acumulado de la solicitud; deben crecer entre ejecuciones.
   > - `wait_type` y `last_wait_type`: espera actual y la más reciente.
   > - `blocking_session_id`: distinto de 0 si otra sesión la bloquea.
   >
   > **Por qué `INNER JOIN` con `sys.dm_exec_sessions`:** `dm_exec_requests` no indica si la sesión es de usuario o de sistema. La unión por `session_id` aporta `is_user_process`, y el `INNER JOIN` descarta las solicitudes sin sesión de usuario.

   ```sql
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
   ```

6. Repita esta consulta cada 10 a 15 segundos mientras se ejecuta la carga.

**Resultado esperado**

```text
First window shows 'Executing query...' status. Second window returns one row for
the workload session with command 'SELECT' or 'EXECUTE', accumulating cpu_time and
logical_reads. wait_type is usually NULL (the task is running on CPU) or shows
values such as 'SOS_SCHEDULER_YIELD', 'PAGEIOLATCH_SH' (during the first seconds,
while pages are read from disk) or 'CXPACKET'/'CXCONSUMER' (during the parallel
sort). last_wait_type shows the most recent wait.
```

**Verificación.** Confirme que la consulta de monitoreo devuelve el `session_id` de la carga con `status = 'running'` o `'runnable'`, y que `cpu_time` y `logical_reads` aumentan entre ejecuciones. Cuando termine la carga, anote el valor de `iterations_per_sec` que devuelve la primera ventana. Lo necesitará en el procedimiento 13.

### 4. Capturar y analizar las estadísticas acumuladas cuando termine la carga

1. Espere a que termine la carga en la primera ventana de consulta. Tarda aproximadamente un minuto.
2. En la ventana de monitoreo, ejecute la siguiente consulta para analizar las estadísticas de espera.

   El filtro excluye las esperas *benignas*: tareas de sistema que esperan de forma rutinaria y no indican ningún cuello de botella. En SQL Server 2022/2025 algunas, como `SOS_WORK_DISPATCHER`, acumulan tiempos enormes y, si no se filtran, ocupan los primeros puestos del ranking.

   > **Qué hace:** devuelve las 15 esperas con más tiempo acumulado desde el procedimiento 1, sin las esperas benignas, y clasifica cada una en una categoría de cuello de botella.
   >
   > **Qué leer en el resultado:**
   > - `wait_time_ms`: tiempo total de espera (recurso + señal).
   > - `resource_wait_ms`: tiempo esperando el recurso (disco, bloqueo, memoria).
   > - `signal_wait_ms`: tiempo que la tarea, ya con el recurso, esperó a que le asignaran CPU.
   > - `pct_total_waits`: peso de esa espera sobre el total filtrado.
   > - `bottleneck_category`: interpretación de la espera.
   >
   > **Por qué la CTE y `SUM(...) OVER()`:** la CTE aplica el filtro una sola vez y la función de ventana calcula el total de todas las filas filtradas sin un `GROUP BY` aparte, de modo que cada fila puede expresar su porcentaje.

   ```sql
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
   ```

**Resultado esperado**

```text
Result set displays the top wait types with columns wait_type (such as
'SOS_SCHEDULER_YIELD', 'PAGEIOLATCH_SH', 'CXPACKET', 'CXCONSUMER'),
waiting_tasks_count, wait_time_ms, resource_wait_ms, signal_wait_ms,
pct_total_waits and bottleneck_category ('CPU Pressure', 'I/O Bottleneck',
'Parallelism'). Some 'Other' rows (for example PREEMPTIVE_* waits) are normal.
```

**Verificación.** Confirme que `SOS_SCHEDULER_YIELD` aparece entre las primeras esperas, indicio de una tarea que consume CPU de forma continua. También debe aparecer `PAGEIOLATCH_SH`, por las lecturas desde disco que se producen después de `DROPCLEANBUFFERS`. Compruebe que `bottleneck_category` clasifica correctamente cada tipo de espera.

### 5. Diagnosticar indicadores de cuellos de botella con métricas de CPU y schedulers

1. En la misma ventana de consulta, ejecute el siguiente script para examinar los patrones de uso de CPU. El porcentaje de *signal wait* (tiempo que una tarea, ya lista, espera a que le asignen CPU) se calcula con el mismo filtro de esperas benignas del procedimiento 4. Si se incluyeran esas esperas, el porcentaje quedaría distorsionado.

   > **Qué hace:** muestra el estado de cada scheduler (uno por núcleo lógico visible) y calcula qué porcentaje del tiempo de espera fue espera de CPU (*signal wait*).
   >
   > **Qué leer en el resultado:**
   > - `runnable_tasks_count`: tareas listas que esperan CPU. Si se mantiene por encima de 0, hay presión de CPU.
   > - `current_tasks_count`, `active_workers_count`: actividad del scheduler.
   > - `pending_disk_io_count`: E/S pendientes de ese scheduler.
   > - `signal_wait_percentage` y `cpu_health_status`: diagnóstico resumido.
   >
   > **Por qué `scheduler_id < 255`:** los schedulers con ID 255 o mayor son internos (DAC, tareas de sistema) y no ejecutan consultas de usuario.

   ```sql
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
   ```

**Resultado esperado**

```text
First result set shows multiple rows (one per CPU core) with scheduler_id values 0-
N, status 'VISIBLE ONLINE', current_tasks_count and runnable_tasks_count values
(typically 0-5), and yield_count values indicating context switches. Second result
set shows signal_wait_percentage (typically 5-25%) and corresponding
cpu_health_status message.
```

**Verificación.** Confirme que el número de valores de `scheduler_id` coincide con la cantidad de núcleos de CPU de la VM. Según el criterio del laboratorio, un `signal_wait_percentage` superior al 20 % indica presión de CPU. Si `runnable_tasks_count` se mantiene por encima de cero, hay consultas esperando tiempo de CPU.

### 6. Analizar cuellos de botella de E/S con estadísticas de archivos y solicitudes pendientes

1. Ejecute la siguiente consulta para examinar el rendimiento de E/S de los archivos de las bases de datos.

   > **Qué hace:** muestra, por cada archivo de datos o de log con actividad, cuántas lecturas y escrituras hizo, cuántos MB movió y cuánto tiempo esperó por el disco.
   >
   > **Qué leer en el resultado:**
   > - `num_of_reads`, `MB_read`: volumen leído desde el inicio del servicio.
   > - `io_stall_read_ms`, `io_stall_write_ms`: tiempo total que las solicitudes esperaron al disco.
   > - `avg_read_latency_ms`, `avg_write_latency_ms`: latencia media por operación; es el indicador principal.
   > - `file_type`: `ROWS` (datos) o `LOG`.
   >
   > **Por qué `INNER JOIN` con `sys.master_files`:** `dm_io_virtual_file_stats` solo devuelve `database_id` y `file_id`. La unión por ambas columnas añade el nombre lógico, el tipo y la ruta física de cada archivo.

   ```sql
   -- [Paso 6] Estadísticas de E/S por archivo
   -- Database file I/O statistics
   SELECT
       DB_NAME(vfs.database_id) AS database_name,
       mf.name AS logical_file_name,
       mf.type_desc AS file_type,
       vfs.num_of_reads,
       vfs.num_of_writes,
       vfs.num_of_bytes_read / 1024 / 1024 AS MB_read,
       vfs.num_of_bytes_written / 1024 / 1024 AS MB_written,
       vfs.io_stall_read_ms,
       vfs.io_stall_write_ms,
       CASE
           WHEN vfs.num_of_reads = 0 THEN 0
           ELSE vfs.io_stall_read_ms / vfs.num_of_reads
       END AS avg_read_latency_ms,
       CASE
           WHEN vfs.num_of_writes = 0 THEN 0
           ELSE vfs.io_stall_write_ms / vfs.num_of_writes
       END AS avg_write_latency_ms,
       mf.physical_name
   FROM sys.dm_io_virtual_file_stats(NULL, NULL) AS vfs
   INNER JOIN sys.master_files AS mf
       ON vfs.database_id = mf.database_id
       AND vfs.file_id = mf.file_id
   WHERE vfs.num_of_reads > 0 OR vfs.num_of_writes > 0
   ORDER BY vfs.io_stall_read_ms + vfs.io_stall_write_ms DESC;
   ```

**Resultado esperado**

```text
Result set displays database files with columns showing database_name (including
'AdventureWorks2025', 'tempdb', 'master'), logical_file_name, file_type ('ROWS' or
'LOG'), I/O counts, MB transferred, io_stall times in milliseconds, and calculated
average latencies. AdventureWorks2025 files should show elevated values from the
workload. avg_read_latency_ms values under 10ms are good; 10-20ms acceptable; over
20ms indicates I/O bottleneck.
```

**Verificación.** Compruebe que el archivo de datos de `AdventureWorks2025` presenta valores de `io_stall_read_ms` y `num_of_reads` mayores que los de otras bases de datos, debido a la carga reciente y a las lecturas posteriores a `DROPCLEANBUFFERS`. Revise que `avg_read_latency_ms` se haya calculado correctamente. Tenga en cuenta que `sys.dm_io_virtual_file_stats` acumula desde el último inicio del servicio y que `DBCC SQLPERF` no la reinicia.

### 7. Identificar las consultas que generan cuellos de botella de E/S

1. Ejecute la siguiente consulta para localizar las consultas con mayor actividad de E/S en la caché de planes.

   > **Qué hace:** lista las 20 sentencias de la caché de planes con más lecturas lógicas acumuladas, junto con su texto y su plan de ejecución.
   >
   > **Qué leer en el resultado:**
   > - `execution_count`: veces que se ejecutó la sentencia.
   > - `avg_logical_reads`: páginas leídas por ejecución. **Anótela** para el informe de promociones.
   > - `avg_cpu_ms`: CPU por ejecución. **Anótela** también.
   > - `query_text`: la sentencia concreta dentro del lote o procedimiento.
   > - `query_plan`: el plan en XML; al hacer clic se abre en forma gráfica.
   >
   > **Por qué dos `CROSS APPLY`:** `dm_exec_query_stats` solo guarda identificadores (`sql_handle`, `plan_handle`). `dm_exec_sql_text` y `dm_exec_query_plan` son funciones que reciben esos identificadores fila por fila, algo que un `JOIN` no permite. El `SUBSTRING` con los *offsets* recorta la sentencia exacta dentro del procedimiento.

   ```sql
   -- [Paso 7] Consultas con más E/S en la caché de planes
   -- Top queries by I/O usage
   SELECT TOP 20
       qs.execution_count,
       qs.total_logical_reads,
       qs.total_logical_reads / qs.execution_count AS avg_logical_reads,
       qs.total_physical_reads,
       qs.total_logical_writes,
       qs.total_elapsed_time / 1000000.0 AS total_elapsed_sec,
       qs.total_worker_time / 1000000.0 AS total_cpu_sec,
       qs.total_worker_time / qs.execution_count / 1000.0 AS avg_cpu_ms,
       SUBSTRING(st.text, (qs.statement_start_offset/2)+1,
           ((CASE qs.statement_end_offset
               WHEN -1 THEN DATALENGTH(st.text)
               ELSE qs.statement_end_offset
           END - qs.statement_start_offset)/2) + 1) AS query_text,
       qp.query_plan,
       qs.creation_time,
       qs.last_execution_time
   FROM sys.dm_exec_query_stats AS qs
   CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
   CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) AS qp
   WHERE st.text NOT LIKE '%sys.dm_exec_query_stats%'
   ORDER BY qs.total_logical_reads DESC;
   ```

**Resultado esperado**

```text
Result set shows top 20 queries sorted by I/O usage. The top row should be the
promotion report from GenerateResourcePressure (SELECT @Lines = COUNT(*) ...
WHERE d.SpecialOfferID = @OfferID) with a high execution_count, total_logical_reads
in the millions and avg_logical_reads around 1,250 (one full scan of
SalesOrderDetail per execution). The full sort (ROW_NUMBER ... ORDER BY
ModifiedDate) appears with few executions. query_plan column contains XML
execution plans.
```

**Verificación.** Compruebe que la consulta principal es el informe de promociones sobre `Sales.SalesOrderDetail`. Anote su `avg_logical_reads` y `avg_cpu_ms`: los comparará en el procedimiento 13. Haga clic en el valor XML de `query_plan` para ver el plan gráfico. Debe mostrar un **Clustered Index Scan** sobre `SalesOrderDetail` y, en verde, una sugerencia de **Missing Index** sobre `SpecialOfferID`. Esa sugerencia es la base de la solución del procedimiento 12.

### 8. Examinar los indicadores de presión de memoria y el estado del buffer pool

1. Ejecute las siguientes consultas para evaluar la configuración y la presión de memoria.

   Tenga en cuenta cómo se leen los contadores de rendimiento:

   - `Buffer cache hit ratio` es una fracción. Su valor real es `cntr_value` dividido entre el contador `Buffer cache hit ratio base`.
   - Los contadores terminados en `/sec` son **acumulados** desde el inicio del servicio. Para obtener el valor por segundo hay que tomar dos muestras y dividir la diferencia entre el tiempo transcurrido. La tercera consulta toma dos muestras separadas por 10 segundos.

   > **Qué hace:** muestra tres cosas:
   > - cómo se reparte la memoria entre los *clerks* (consumidores);
   > - el PLE y el porcentaje de aciertos en caché;
   > - las tasas reales por segundo de lecturas, escrituras y *lazy writes*.
   >
   > **Qué leer en el resultado:**
   > - `clerk_type`, `memory_mb`, `pct_total`: quién usa la memoria (`MEMORYCLERK_SQLBUFFERPOOL` debería encabezar la lista).
   > - `Page life expectancy`: segundos que una página permanece en caché.
   > - `Buffer cache hit ratio (%)`: porcentaje de lecturas resueltas desde memoria.
   > - `per_second`: tasa real de cada contador `/sec` durante los 10 segundos.
   >
   > **Por qué los dos `INNER JOIN` de `dm_os_performance_counters`:**
   > - El primero une el contador con su contador *base*: el porcentaje solo es válido como `valor / base`.
   > - El segundo une la muestra guardada en `@sample` con la lectura actual para calcular la diferencia.

   ```sql
   -- [Paso 8] Memoria: clerks, PLE, hit ratio y contadores por segundo
   -- Memory clerks and buffer pool usage
   SELECT
       type AS clerk_type,
       SUM(pages_kb) / 1024 AS memory_mb,
       SUM(pages_kb) / 1024.0 /
           (SELECT SUM(pages_kb) / 1024.0 FROM sys.dm_os_memory_clerks) * 100 AS pct_total
   FROM sys.dm_os_memory_clerks
   GROUP BY type
   HAVING SUM(pages_kb) / 1024 > 10
   ORDER BY memory_mb DESC;
   -- Page life expectancy and buffer cache hit ratio (point-in-time values)
   SELECT
       'Page life expectancy' AS counter_name,
       CAST(ple.cntr_value AS DECIMAL(18,2)) AS value,
       CASE
           WHEN ple.cntr_value < 300 THEN 'Critical - Memory Pressure'
           WHEN ple.cntr_value < 1000 THEN 'Warning - Monitor Closely'
           ELSE 'Healthy'
       END AS status
   FROM sys.dm_os_performance_counters AS ple
   WHERE ple.object_name LIKE '%Buffer Manager%'
     AND ple.counter_name = 'Page life expectancy'
   UNION ALL
   SELECT
       'Buffer cache hit ratio (%)',
       CAST(100.0 * v.cntr_value / NULLIF(b.cntr_value, 0) AS DECIMAL(18,2)),
       CASE
           WHEN 100.0 * v.cntr_value / NULLIF(b.cntr_value, 0) < 95 THEN 'Warning'
           ELSE 'Healthy'
       END
   FROM sys.dm_os_performance_counters AS v
   INNER JOIN sys.dm_os_performance_counters AS b
       ON b.object_name = v.object_name
      AND b.counter_name = 'Buffer cache hit ratio base'
   WHERE v.object_name LIKE '%Buffer Manager%'
     AND v.counter_name = 'Buffer cache hit ratio';
   -- Per-second counters: two samples 10 seconds apart
   DECLARE @sample TABLE (counter_name NVARCHAR(128), cntr_value BIGINT);
   INSERT INTO @sample (counter_name, cntr_value)
   SELECT RTRIM(counter_name), cntr_value
   FROM sys.dm_os_performance_counters
   WHERE object_name LIKE '%Buffer Manager%'
     AND counter_name IN ('Lazy writes/sec', 'Page reads/sec', 'Page writes/sec');
   WAITFOR DELAY '00:00:10';
   SELECT
       s.counter_name,
       CAST((pc.cntr_value - s.cntr_value) / 10.0 AS DECIMAL(18,2)) AS per_second,
       CASE
           WHEN s.counter_name = 'Lazy writes/sec'
                AND (pc.cntr_value - s.cntr_value) / 10.0 > 20 THEN 'Warning - Memory Pressure'
           ELSE 'Normal'
       END AS status
   FROM @sample AS s
   INNER JOIN sys.dm_os_performance_counters AS pc
       ON RTRIM(pc.counter_name) = s.counter_name
      AND pc.object_name LIKE '%Buffer Manager%'
   ORDER BY s.counter_name;
   ```

**Resultado esperado**

```text
First result set shows memory distribution across clerk types with
'MEMORYCLERK_SQLBUFFERPOOL' typically consuming the largest memory_mb allocation,
followed by 'CACHESTORE_SQLCP' for plan cache and other clerks. Second result set
shows 'Page life expectancy' in seconds and 'Buffer cache hit ratio (%)' (should be
> 95%), each with a status. Third result set (after 10 seconds) shows real
per-second rates for 'Lazy writes/sec', 'Page reads/sec' and 'Page writes/sec'
(typically close to 0 when the workload is not running).
```

**Verificación.** Confirme que `MEMORYCLERK_SQLBUFFERPOOL` registra la mayor asignación de memoria. Revise `Page life expectancy`. El umbral de 300 segundos es una referencia histórica de servidores con poca memoria; en la práctica importan más la **tendencia** (caídas bruscas y sostenidas) y la relación con la memoria del servidor. Tras `DROPCLEANBUFFERS`, el PLE puede aparecer bajo porque el buffer pool se acaba de vaciar. `Buffer cache hit ratio (%)` debería estar cerca de 100.

### 9. Investigar las concesiones de memoria y el uso de memoria de trabajo de las consultas

1. Ejecute el siguiente script para examinar las solicitudes de concesión de memoria actuales y recientes. Las concesiones solo existen mientras la consulta se ejecuta. Para ver filas, ejecute el script **mientras corre la carga**: inicie `EXEC dbo.GenerateResourcePressure @DurationSeconds = 60;` en otra ventana y ejecute esta consulta varias veces. El ordenamiento que la carga hace cada 5 segundos solicita una concesión de memoria.

   > **Qué hace:** lista las concesiones de memoria activas o en cola en ese momento y cuenta cuántas consultas esperan memoria.
   >
   > **Qué leer en el resultado:**
   > - `requested_memory_mb` y `granted_memory_mb`: memoria que la consulta pidió y la que recibió.
   > - `used_memory_mb` y `max_used_memory_mb`: memoria que realmente usó. Si es muy inferior a la concedida, la estimación fue excesiva.
   > - `wait_time_ms` y `grant_time`: si `grant_time` es `NULL`, la consulta sigue en cola (espera `RESOURCE_SEMAPHORE`).
   > - `queries_waiting_for_memory`: debe ser 0.
   >
   > **Por qué `LEFT JOIN` y `OUTER APPLY`:**
   > - Una concesión puede existir un instante después de que su solicitud haya terminado. El `LEFT JOIN` con `dm_exec_requests` conserva la fila aunque no haya solicitud asociada.
   > - El `OUTER APPLY` con `dm_exec_sql_text` obtiene el texto cuando existe `sql_handle` y devuelve `NULL` cuando no, sin eliminar la fila. Un `CROSS APPLY` sí la eliminaría.

   ```sql
   -- [Paso 9] Concesiones de memoria (ejecutar mientras corre la carga)
   -- Current memory grants
   SELECT
       mg.session_id,
       mg.request_id,
       mg.requested_memory_kb / 1024 AS requested_memory_mb,
       mg.granted_memory_kb / 1024 AS granted_memory_mb,
       mg.used_memory_kb / 1024 AS used_memory_mb,
       mg.max_used_memory_kb / 1024 AS max_used_memory_mb,
       mg.grant_time,
       mg.timeout_sec,
       mg.resource_semaphore_id,
       mg.wait_time_ms,
       mg.wait_order,
       r.status,
       r.command,
       SUBSTRING(st.text, (r.statement_start_offset/2)+1,
           ((CASE r.statement_end_offset
               WHEN -1 THEN DATALENGTH(st.text)
               ELSE r.statement_end_offset
           END - r.statement_start_offset)/2) + 1) AS query_text
   FROM sys.dm_exec_query_memory_grants AS mg
   LEFT JOIN sys.dm_exec_requests AS r
       ON mg.session_id = r.session_id
       AND mg.request_id = r.request_id
   OUTER APPLY sys.dm_exec_sql_text(r.sql_handle) AS st
   ORDER BY mg.granted_memory_kb DESC;
   -- Check for queries waiting for memory grants
   SELECT
       COUNT(*) AS queries_waiting_for_memory,
       SUM(requested_memory_kb) / 1024 AS total_requested_mb
   FROM sys.dm_exec_query_memory_grants
   WHERE grant_time IS NULL;
   ```

**Resultado esperado**

```text
If the workload is running, the first query occasionally returns a row for the
workload session while the ROW_NUMBER ... ORDER BY ModifiedDate sort executes,
showing requested vs. granted memory in MB and the query text. Most of the time it
returns no rows, because the sort lasts only a fraction of a second. The second
query returns queries_waiting_for_memory = 0 and a NULL total_requested_mb. If
queries were waiting (wait_time_ms > 0 or queries_waiting_for_memory > 0), this
would indicate memory pressure with RESOURCE_SEMAPHORE waits.
```

**Verificación.** Si la primera consulta devuelve un conjunto vacío, es normal: la concesión dura muy poco. Repita la consulta varias veces mientras corre la carga. Si devuelve filas, verifique que `granted_memory_mb` sea menor o igual que `requested_memory_mb` y que `status` muestre `running` o `suspended`. Si no hay consultas en espera, no hay presión de concesiones de memoria en ese momento.

### 10. Revisar las estadísticas de espera por paralelismo y la configuración de MAXDOP

1. Ejecute las siguientes consultas para analizar la ejecución en paralelo y su configuración.

   > **Qué hace:** devuelve tres resultados:
   > - las esperas de paralelismo acumuladas;
   > - los valores de `max degree of parallelism` y `cost threshold for parallelism`;
   > - las 10 sentencias en caché que usaron más de un hilo.
   >
   > **Qué leer en el resultado:**
   > - `avg_wait_ms` de `CXPACKET`/`CXCONSUMER`: duración media de la sincronización entre hilos.
   > - `configured_value` y `current_value`: si difieren, hay un cambio pendiente de `RECONFIGURE`.
   > - `parallelism_factor`: CPU dividida entre tiempo transcurrido; un valor mayor que 1 indica que varios hilos trabajaron a la vez.
   > - `max_dop`: hilos máximos que usó la sentencia.
   >
   > **Por qué `CROSS APPLY`:** como en el procedimiento 7, `dm_exec_sql_text` recibe el `sql_handle` de cada fila de `dm_exec_query_stats` para devolver el texto de la sentencia.

   ```sql
   -- [Paso 10] Esperas de paralelismo y configuración de MAXDOP
   -- Parallelism wait statistics
   SELECT
       wait_type,
       waiting_tasks_count,
       wait_time_ms,
       max_wait_time_ms,
       signal_wait_time_ms,
       wait_time_ms / NULLIF(waiting_tasks_count, 0) AS avg_wait_ms
   FROM sys.dm_os_wait_stats
   WHERE wait_type IN ('CXPACKET', 'CXCONSUMER', 'CXSYNC_PORT', 'CXSYNC_CONSUMER')
       AND waiting_tasks_count > 0
   ORDER BY wait_time_ms DESC;
   -- Current MAXDOP and parallelism settings
   SELECT
       name AS configuration_option,
       value AS configured_value,
       value_in_use AS current_value,
       description
   FROM sys.configurations
   WHERE name IN ('max degree of parallelism', 'cost threshold for parallelism')
   ORDER BY name;
   -- Parallel query execution statistics
   SELECT TOP 10
       qs.execution_count,
       qs.total_worker_time / 1000000.0 AS total_cpu_sec,
       qs.total_elapsed_time / 1000000.0 AS total_elapsed_sec,
       CAST(CAST(qs.total_worker_time AS DECIMAL(18,2))
            / NULLIF(qs.total_elapsed_time, 0) AS DECIMAL(10,2)) AS parallelism_factor,
       qs.max_dop,
       SUBSTRING(st.text, (qs.statement_start_offset/2)+1,
           ((CASE qs.statement_end_offset
               WHEN -1 THEN DATALENGTH(st.text)
               ELSE qs.statement_end_offset
           END - qs.statement_start_offset)/2) + 1) AS query_text
   FROM sys.dm_exec_query_stats AS qs
   CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
   WHERE qs.max_dop > 1
   ORDER BY qs.total_worker_time DESC;
   ```

**Resultado esperado**

```text
First result set shows CXPACKET and CXCONSUMER wait types if parallel queries
executed (the workload's full sort usually qualifies for a parallel plan). Second
result set displays max degree of parallelism (0 = all available CPUs, or the value
configured at setup) and cost threshold for parallelism (default 5). Third result
set shows parallel queries with parallelism_factor > 1, meaning CPU time exceeded
elapsed time because several threads worked at the same time, together with the
query_text and the max_dop used.
```

**Verificación.** Compruebe que aparecen los valores de configuración del paralelismo. Si `CXPACKET` presenta un `wait_time_ms` alto y el `parallelism_factor` supera ampliamente 1 en muchas consultas, considere ajustar `MAXDOP` o `cost threshold for parallelism`. En esta carga, el informe de promociones suele ejecutarse en serie y el ordenamiento completo, en paralelo. Si la VM tiene una sola CPU, el tercer conjunto de resultados estará vacío.

### 11. Crear una vista para monitorear las estadísticas de espera

1. Ejecute el siguiente script para crear una vista que facilite el monitoreo posterior. La vista se crea en `AdventureWorks2025` y no en `master`: conviene evitar los objetos de usuario en las bases de sistema. Consultar `sys.dm_os_wait_stats` desde cualquier base devuelve los datos de toda la instancia.

   > **Qué hace:** crea la vista `dbo.vwWaitStatsAnalysis`, que encapsula el filtro de esperas benignas, la categoría y una recomendación por tipo de espera, y la prueba con un `SELECT TOP 15`.
   >
   > **Qué leer en el resultado:**
   > - `bottleneck_category`: área afectada (CPU, E/S, memoria, bloqueos, red).
   > - `pct_total_waits`: peso de la espera. La vista solo muestra las que superan el 0,1 %.
   > - `recommendation`: primera acción sugerida para esa espera.
   >
   > **Por qué crear una vista (`CREATE OR ALTER VIEW`):** el filtro de esperas benignas ocupa más de 20 líneas. Con la vista, los procedimientos 13 y 14 y cualquier monitoreo posterior consultan la misma lógica con un `SELECT` corto, sin riesgo de copiarla mal.

   ```sql
   -- [Paso 11] Crear la vista dbo.vwWaitStatsAnalysis
   USE AdventureWorks2025;
   GO
   CREATE OR ALTER VIEW dbo.vwWaitStatsAnalysis
   AS
   WITH WaitStats AS (
       SELECT
           wait_type,
           wait_time_ms,
           waiting_tasks_count,
           wait_time_ms - signal_wait_time_ms AS resource_wait_ms,
           signal_wait_time_ms AS signal_wait_ms,
           CAST(100.0 * wait_time_ms / NULLIF(SUM(wait_time_ms) OVER(), 0) AS DECIMAL(5,2))
               AS pct_total_waits,
           CASE
               WHEN wait_type LIKE 'PAGEIOLATCH%' THEN 'I/O - Data Page'
               WHEN wait_type LIKE 'WRITELOG%' THEN 'I/O - Transaction Log'
               WHEN wait_type LIKE 'RESOURCE_SEMAPHORE%' THEN 'Memory - Grant Queue'
               WHEN wait_type LIKE 'SOS_SCHEDULER_YIELD%' THEN 'CPU - Scheduler Yield'
               WHEN wait_type IN ('CXPACKET', 'CXCONSUMER') THEN 'CPU - Parallelism'
               WHEN wait_type LIKE 'LCK_%' THEN 'Blocking - Lock'
               WHEN wait_type LIKE 'PAGELATCH%' THEN 'Contention - Page Latch'
               WHEN wait_type LIKE 'ASYNC_NETWORK_IO%' THEN 'Network - Client Delay'
               ELSE 'Other'
           END AS bottleneck_category,
           CASE
               WHEN wait_type LIKE 'PAGEIOLATCH%' THEN 'Check disk latency and I/O subsystem'
               WHEN wait_type LIKE 'WRITELOG%' THEN 'Optimize transaction log disk or reduce transaction size'
               WHEN wait_type LIKE 'RESOURCE_SEMAPHORE%' THEN 'Increase server memory or optimize query memory grants'
               WHEN wait_type LIKE 'SOS_SCHEDULER_YIELD%' THEN 'Reduce CPU usage or add CPU resources'
               WHEN wait_type IN ('CXPACKET', 'CXCONSUMER') THEN 'Adjust MAXDOP or cost threshold for parallelism'
               WHEN wait_type LIKE 'LCK_%' THEN 'Optimize queries to reduce lock duration'
               WHEN wait_type LIKE 'ASYNC_NETWORK_IO%' THEN 'Check client application row consumption'
               ELSE 'Research specific wait type'
           END AS recommendation
       FROM sys.dm_os_wait_stats
       WHERE wait_time_ms > 100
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
   SELECT
       wait_type,
       bottleneck_category,
       waiting_tasks_count,
       wait_time_ms,
       resource_wait_ms,
       signal_wait_ms,
       pct_total_waits,
       recommendation
   FROM WaitStats
   WHERE pct_total_waits > 0.1;
   GO
   -- Test the view
   SELECT TOP 15 *
   FROM dbo.vwWaitStatsAnalysis
   ORDER BY wait_time_ms DESC;
   ```

**Resultado esperado**

```text
View creation message: 'Commands completed successfully.' Query results display top
15 wait types with categorized bottleneck_category values ('CPU - Scheduler Yield',
'I/O - Data Page', etc.), percentage of total waits, and actionable recommendation
text for each wait type.
```

**Verificación.** En **Object Explorer**, expanda **AdventureWorks2025 > Views** y compruebe que existe `dbo.vwWaitStatsAnalysis`. El resultado debería mostrar tipos de espera relevantes con sus recomendaciones. Guarde la consulta para usarla en monitoreos posteriores.

### 12. Aplicar una solución al cuello de botella de CPU identificado

1. El análisis señala una consulta responsable de la mayor parte del trabajo: el informe de promociones (procedimiento 7). Se ejecuta continuamente y, sin un índice por `SpecialOfferID`, cada ejecución recorre las aproximadamente 1 250 páginas de `Sales.SalesOrderDetail`. La solución es crear el índice que sugiere el plan, el **Missing Index** del procedimiento 7:

   - **Clave `SpecialOfferID`:** permite un *Index Seek* directo a las líneas de la oferta.
   - **`INCLUDE (OrderQty, UnitPrice, UnitPriceDiscount)`:** cubre las columnas que usa el cálculo de ingresos, de modo que no hacen falta *Key Lookups* a la tabla. `SalesOrderID` ya forma parte del índice de forma implícita, porque es la clave del índice clustered, y sirve para `COUNT(DISTINCT d.SalesOrderID)`.

   Un índice cuya clave empiece por `SalesOrderID` no serviría: duplicaría la clave del índice clustered y no ayudaría a filtrar por `SpecialOfferID`.

   > **Qué hace:** crea el índice no clustered `IX_SalesOrderDetail_SpecialOfferID` y verifica su tamaño y su fragmentación.
   >
   > **Qué leer en el resultado:**
   > - `page_count`: páginas del nuevo índice. Debe ser muy inferior a las del índice clustered, porque solo guarda cuatro columnas más la clave.
   > - `avg_fragmentation_in_percent`: cercano a 0, porque el índice se acaba de construir.
   >
   > **Por qué `CREATE INDEX`:** es la solución directa al *scan* repetido que detectaron los procedimientos 4 y 7.
   >
   > **Por qué `INNER JOIN` con `sys.dm_db_index_physical_stats`:** la función devuelve estadísticas físicas por `object_id` e `index_id`, pero no el nombre del índice. La unión con `sys.indexes` por esas dos columnas permite filtrar por nombre. El modo `LIMITED` es el más rápido porque solo lee los niveles superiores del árbol.

   ```sql
   -- [Paso 12] Crear el índice de cobertura por SpecialOfferID
   USE AdventureWorks2025;
   GO
   -- Covering index for the promotion report (suggested by the Missing Index)
   CREATE NONCLUSTERED INDEX IX_SalesOrderDetail_SpecialOfferID
   ON Sales.SalesOrderDetail (SpecialOfferID)
   INCLUDE (OrderQty, UnitPrice, UnitPriceDiscount);
   GO
   -- Verify index creation
   SELECT
       OBJECT_NAME(i.object_id) AS table_name,
       i.name AS index_name,
       i.type_desc,
       ps.page_count,
       ps.avg_fragmentation_in_percent
   FROM sys.indexes AS i
   INNER JOIN sys.dm_db_index_physical_stats(
       DB_ID('AdventureWorks2025'),
       OBJECT_ID('Sales.SalesOrderDetail'),
       NULL, NULL, 'LIMITED') AS ps
       ON i.object_id = ps.object_id
       AND i.index_id = ps.index_id
   WHERE i.name = 'IX_SalesOrderDetail_SpecialOfferID';
   ```

**Resultado esperado**

```text
Index creation message: 'Commands completed successfully.' Query results show one
row with table_name 'SalesOrderDetail', index_name
'IX_SalesOrderDetail_SpecialOfferID', type_desc 'NONCLUSTERED', page_count value
(a few hundred pages, much smaller than the ~1,250 pages of the clustered index),
and avg_fragmentation_in_percent near 0% for the new index.
```

**Verificación.** En **Object Explorer**, confirme que el índice existe en **AdventureWorks2025 > Tables > Sales.SalesOrderDetail > Indexes**. Compruebe que `page_count > 0`, lo cual indica que el índice se creó con datos.

### 13. Repetir la carga de trabajo y comparar las estadísticas para medir la mejora

1. Reinicie las estadísticas de espera y vacíe el buffer pool para partir de las mismas condiciones que en el procedimiento 3.

   > **Qué hace:** pone a cero las estadísticas de espera, escribe a disco las páginas modificadas y vacía la caché de datos.
   >
   > **Qué leer en el resultado:** solo mensajes `DBCC execution completed`. No devuelve filas.
   >
   > **Por qué:** para comparar antes y después, ambas ejecuciones deben partir de la caché vacía y de contadores en cero. Así, la diferencia se debe solo al índice.

   ```sql
   -- [Paso 13] Reiniciar esperas y vaciar el buffer pool
   DBCC SQLPERF('sys.dm_os_wait_stats', CLEAR);
   GO
   USE AdventureWorks2025;
   GO
   CHECKPOINT;
   DBCC DROPCLEANBUFFERS;
   GO
   ```

2. Vuelva a ejecutar el procedimiento de carga con la **misma duración** que en el procedimiento 3. Solo una duración idéntica permite comparar los totales de ambas ejecuciones.

   > **Qué hace:** ejecuta la misma carga durante 60 segundos, ahora con el índice disponible.
   >
   > **Qué leer en el resultado:** `iterations_per_sec`. Compárelo con el valor anotado en el procedimiento 3.
   >
   > **Por qué:** con la misma duración, la diferencia en iteraciones mide directamente cuánto trabajo útil más se hace por segundo.

   ```sql
   -- [Paso 13] Repetir la carga con el índice
   USE AdventureWorks2025;
   GO
   EXEC dbo.GenerateResourcePressure @DurationSeconds = 60;
   GO
   ```

3. Cuando termine la carga, compare los resultados:

   > **Qué hace:** devuelve tres resultados:
   > - las esperas principales después de la mejora;
   > - el total de espera y el porcentaje de *signal wait*;
   > - el trabajo por ejecución de cada sentencia del procedimiento de carga.
   >
   > **Qué leer en el resultado:**
   > - `signal_wait_pct`: proporción de espera de CPU sobre el total.
   > - `execution_count`: el informe de promociones debe tener muchas más ejecuciones que antes.
   > - `avg_logical_reads` y `avg_cpu_ms`: compárelos con los anotados en el procedimiento 7; deben bajar de forma notable.
   >
   > **Por qué `CROSS APPLY` y el filtro por `objectid`:** `dm_exec_sql_text` devuelve también `objectid` y `dbid` del módulo al que pertenece la sentencia. Filtrar por `OBJECT_ID('dbo.GenerateResourcePressure')` aísla las sentencias del procedimiento de carga sin depender de buscar texto con `LIKE`.

   ```sql
   -- [Paso 13] Comparar esperas y trabajo por ejecución
   USE AdventureWorks2025;
   GO
   -- Wait statistics after the fix
   SELECT TOP 10 *
   FROM dbo.vwWaitStatsAnalysis
   ORDER BY wait_time_ms DESC;
   -- Aggregate wait metrics (benign waits already excluded by the view)
   SELECT
       SUM(wait_time_ms) AS total_wait_ms,
       SUM(signal_wait_ms) AS total_signal_wait_ms,
       CAST(100.0 * SUM(signal_wait_ms) / NULLIF(SUM(wait_time_ms), 0) AS DECIMAL(5,2))
           AS signal_wait_pct
   FROM dbo.vwWaitStatsAnalysis;
   -- Work per execution of the promotion report (compare with step 7)
   SELECT
       qs.execution_count,
       qs.total_logical_reads / qs.execution_count AS avg_logical_reads,
       qs.total_worker_time / qs.execution_count / 1000.0 AS avg_cpu_ms,
       SUBSTRING(st.text, (qs.statement_start_offset/2)+1,
           ((CASE qs.statement_end_offset
               WHEN -1 THEN DATALENGTH(st.text)
               ELSE qs.statement_end_offset
           END - qs.statement_start_offset)/2) + 1) AS query_text
   FROM sys.dm_exec_query_stats AS qs
   CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
   WHERE st.objectid = OBJECT_ID('dbo.GenerateResourcePressure')
     AND st.dbid = DB_ID()
   ORDER BY qs.execution_count DESC;
   ```

**Resultado esperado**

```text
The workload returns a much higher iterations_per_sec than in step 3 (typically
tens of times higher), because each promotion report now performs an Index Seek
instead of a full scan. The third query shows avg_logical_reads for the promotion
report dropping from ~1,250 to a few dozen pages, and avg_cpu_ms dropping
accordingly. PAGEIOLATCH_SH waits are lower because fewer pages must be read from
disk. SOS_SCHEDULER_YIELD may remain similar: the workload is a loop that keeps
the CPU busy by design, but it now completes far more useful work in the same time.
```

**Verificación.** Compare `iterations_per_sec` con el valor anotado en el procedimiento 3 y `avg_logical_reads`/`avg_cpu_ms` con los del procedimiento 7. Ambos deben mejorar de forma notable. Calcule el porcentaje de mejora del rendimiento: `(iteraciones_después - iteraciones_antes) / iteraciones_antes × 100`.

> **Lección clave.** Las estadísticas de espera indican **en qué** se va el tiempo, no **cuánto trabajo útil** se hace. Un bucle que mantiene la CPU ocupada seguirá mostrando `SOS_SCHEDULER_YIELD` tras la optimización. La mejora se mide en trabajo por ejecución (lecturas, CPU) y en rendimiento (ejecuciones por segundo). Por eso los dos parámetros que se comparan son la duración idéntica de la carga y el trabajo por iteración.

### 14. Documentar los hallazgos y generar un informe de baseline de rendimiento

1. Ejecute el siguiente script para generar un informe de baseline de rendimiento.

   > **Qué hace:** genera un informe de baseline en cuatro resultados: información del sistema, esperas agrupadas por categoría, las 5 bases con más E/S y el estado de la memoria.
   >
   > **Qué leer en el resultado:**
   > - `cpu_count`, `memory_gb`: recursos de la VM, para dar contexto a las cifras.
   > - `pct_of_waits` por `bottleneck_category`: qué área concentra las esperas después de la mejora.
   > - `avg_read_latency_ms` por base: latencia media de lectura.
   > - `health_status`: interpretación de PLE y del porcentaje de aciertos en caché.
   >
   > **Por qué `GROUP BY database_id` y el `INNER JOIN` de contadores:**
   > - `dm_io_virtual_file_stats` devuelve una fila por archivo; agrupar por base suma datos y log.
   > - Como en el procedimiento 8, el porcentaje de aciertos solo es válido dividido entre su contador base.

   ```sql
   -- [Paso 14] Informe de baseline de rendimiento
   USE AdventureWorks2025;
   GO
   -- Performance baseline report
   SELECT
       'System Information' AS section,
       @@SERVERNAME AS server_name,
       @@VERSION AS sql_version,
       (SELECT sqlserver_start_time FROM sys.dm_os_sys_info) AS start_time,
       (SELECT cpu_count FROM sys.dm_os_sys_info) AS cpu_count,
       CAST((SELECT physical_memory_kb / 1024.0 / 1024 FROM sys.dm_os_sys_info)
            AS DECIMAL(10,2)) AS memory_gb;
   -- Top wait categories summary
   SELECT
       'Wait Categories' AS section,
       bottleneck_category,
       COUNT(*) AS wait_type_count,
       SUM(wait_time_ms) AS total_wait_ms,
       SUM(pct_total_waits) AS pct_of_waits
   FROM dbo.vwWaitStatsAnalysis
   GROUP BY bottleneck_category
   ORDER BY total_wait_ms DESC;
   -- Top I/O intensive databases
   SELECT TOP 5
       'I/O Performance' AS section,
       DB_NAME(database_id) AS database_name,
       SUM(num_of_reads + num_of_writes) AS total_io_operations,
       SUM(num_of_bytes_read + num_of_bytes_written) / 1024 / 1024 AS total_mb,
       SUM(io_stall_read_ms) / NULLIF(SUM(num_of_reads), 0) AS avg_read_latency_ms,
       SUM(io_stall_write_ms) / NULLIF(SUM(num_of_writes), 0) AS avg_write_latency_ms
   FROM sys.dm_io_virtual_file_stats(NULL, NULL)
   GROUP BY database_id
   ORDER BY total_io_operations DESC;
   -- Memory health summary
   SELECT
       'Memory Status' AS section,
       'Page life expectancy' AS counter_name,
       CAST(cntr_value AS DECIMAL(18,2)) AS current_value,
       CASE WHEN cntr_value < 300 THEN 'Critical'
            WHEN cntr_value < 1000 THEN 'Warning'
            ELSE 'Healthy' END AS health_status
   FROM sys.dm_os_performance_counters
   WHERE object_name LIKE '%Buffer Manager%'
     AND counter_name = 'Page life expectancy'
   UNION ALL
   SELECT
       'Memory Status',
       'Buffer cache hit ratio (%)',
       CAST(100.0 * v.cntr_value / NULLIF(b.cntr_value, 0) AS DECIMAL(18,2)),
       CASE WHEN 100.0 * v.cntr_value / NULLIF(b.cntr_value, 0) < 90 THEN 'Poor'
            WHEN 100.0 * v.cntr_value / NULLIF(b.cntr_value, 0) < 95 THEN 'Fair'
            ELSE 'Good' END
   FROM sys.dm_os_performance_counters AS v
   INNER JOIN sys.dm_os_performance_counters AS b
       ON b.object_name = v.object_name
      AND b.counter_name = 'Buffer cache hit ratio base'
   WHERE v.object_name LIKE '%Buffer Manager%'
     AND v.counter_name = 'Buffer cache hit ratio';
   ```

**Resultado esperado**

```text
Four result sets: (1) System info showing server name, SQL version string with 2025
designation, start time, CPU count matching VM cores, and memory in GB; (2) Wait
categories summarized showing bottleneck_category types with aggregated wait times
and percentages; (3) Top 5 databases by I/O with AdventureWorks2025 likely at top
showing operation counts, MB transferred, and latency metrics; (4) Memory health
metrics (Page life expectancy and Buffer cache hit ratio %) with current values and
health status interpretations.
```

**Verificación.** Revise los cuatro conjuntos de resultados y guárdelos para compararlos con mediciones posteriores. Compruebe que `AdventureWorks2025` aparece entre las bases de datos con más actividad de E/S y que `health_status` muestra `Good` en `Buffer cache hit ratio`. `Page life expectancy` puede mostrar un valor bajo justo después de `DROPCLEANBUFFERS`; interprételo como tendencia, no como valor aislado.

### 15. Limpiar los objetos del laboratorio

1. Elimine los objetos creados durante el laboratorio para devolver `AdventureWorks2025` a su estado original. Si quiere seguir usando la vista `dbo.vwWaitStatsAnalysis` para monitorear, omita la línea que la elimina.

   > **Qué hace:** elimina el índice, el procedimiento y la vista del laboratorio, y comprueba que ya no existen.
   >
   > **Qué leer en el resultado:** `lab_index`, `lab_procedure` y `lab_view` deben valer 0 (o `lab_view = 1` si conservó la vista).
   >
   > **Por qué `DROP ... IF EXISTS`:** el script no falla si algún objeto ya se eliminó, así que se puede ejecutar varias veces. Eliminar el índice devuelve `Sales.SalesOrderDetail` a su estructura original.

   ```sql
   -- [Paso 15] Limpiar los objetos del laboratorio
   USE AdventureWorks2025;
   GO
   DROP INDEX IF EXISTS IX_SalesOrderDetail_SpecialOfferID ON Sales.SalesOrderDetail;
   DROP PROCEDURE IF EXISTS dbo.GenerateResourcePressure;
   DROP VIEW IF EXISTS dbo.vwWaitStatsAnalysis;   -- optional: keep it for monitoring
   GO
   -- Verify cleanup
   SELECT
       (SELECT COUNT(*) FROM sys.indexes
        WHERE name = 'IX_SalesOrderDetail_SpecialOfferID')            AS lab_index,
       (SELECT COUNT(*) FROM sys.objects
        WHERE object_id = OBJECT_ID('dbo.GenerateResourcePressure'))  AS lab_procedure,
       (SELECT COUNT(*) FROM sys.objects
        WHERE object_id = OBJECT_ID('dbo.vwWaitStatsAnalysis'))       AS lab_view;
   ```

**Resultado esperado**

```text
lab_index  lab_procedure  lab_view
0          0              0
```

**Verificación.** Confirme que los tres contadores valen `0`, o que `lab_view = 1` si decidió conservar la vista. En **Object Explorer**, actualice `AdventureWorks2025` y compruebe que el índice y el procedimiento ya no aparecen.
