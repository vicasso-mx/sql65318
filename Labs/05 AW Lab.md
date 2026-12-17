# Laboratorio 5. Diagnóstico y resolución de bloqueos y deadlocks (AdventureWorks2025)

**Objetivo.** Provocar, diagnosticar y resolver bloqueos y deadlocks reales sobre `AdventureWorks2025`:

- Capturar evidencias con Extended Events.
- Identificar cadenas de bloqueo con DMV.
- Interpretar grafos de deadlock.
- Aplicar las soluciones habituales: orden de acceso consistente, `UPDLOCK` y `READ COMMITTED SNAPSHOT`.

**Tiempo estimado.** 60 minutos.

**Plataforma.** Portal de Azure con una VM de Windows Server que ejecuta SQL Server 2025 y SSMS 22.

## Requisitos previos

- Acceso al portal de Azure y VM `65318-SQL-SRV` en ejecución, accesible por RDP.
- SQL Server 2025 Developer Edition y SSMS 22.
- Permisos `sysadmin` en la instancia.
- Base de datos `AdventureWorks2025` restaurada.

## Escenario de negocio

En AdventureWorks conviven varios procesos que modifican los mismos datos:

| Proceso | Qué hace | Tablas |
| --- | --- | --- |
| Revisión de crédito | Marca un pedido como "en revisión" y tarda en confirmar. | `Sales.SalesOrderHeader` |
| Recepción de inventario | Suma unidades recibidas al inventario y actualiza la ficha del producto. | `Production.ProductInventory` → `Production.Product` |
| Actualización de precios | Sube el precio de un producto y marca su inventario como revisado. | `Production.Product` → `Production.ProductInventory` |
| Reserva de stock | Consulta el stock y, si hay suficiente, lo descuenta. | `Production.ProductInventory` |

Los usuarios reportan pantallas que "se congelan" y errores `1205` esporádicos. En este laboratorio reproducirá cada problema de forma controlada, lo diagnosticará y lo resolverá.

> **Sin cambios permanentes.** Todas las modificaciones de datos se hacen dentro de transacciones que terminan en `ROLLBACK`. Al final del laboratorio, los datos de `AdventureWorks2025` quedan como al principio (procedimiento 16).

## Cómo ejecutar los escenarios concurrentes

Este laboratorio usa **tres ventanas de consulta** de SSMS conectadas a la misma instancia:

| Ventana | Uso |
| --- | --- |
| **Sesión A** | Primer proceso de cada escenario. |
| **Sesión B** | Segundo proceso de cada escenario. |
| **Monitor** | Consultas de diagnóstico. Nunca deja transacciones abiertas. |

Reglas para garantizar los resultados:

1. Cada bloque de código lleva en su primera línea una **etiqueta** como `-- [Escenario 2 · A1] Ejecutar en Sesión A`. Ejecútelo **solo** en la ventana indicada.
2. Ejecute los bloques **exactamente en el orden** de la tabla de cada escenario.
3. Ejecute **un bloque cada vez**. Antes de presionar **F5**, borre el contenido de la ventana y pegue solo el bloque nuevo; o bien selecciónelo con el ratón y presione **F5**, que ejecuta solo la selección.
4. Si un bloque se queda en **Executing query…**, es lo esperado cuando la tabla lo indica. **No lo cancele.** Pase a la ventana siguiente.
5. Si algo sale de orden, ejecute el bloque **[Reinicio]** del procedimiento 1 en las sesiones A y B y repita el escenario desde el principio.

## Cómo leer las fichas

Antes de cada bloque hay una ficha breve:

> **Qué hace:** acción del script.
> **Qué leer en el resultado:** columnas o mensajes relevantes.
> **Por qué:** motivo del paso y, cuando aplica, por qué se usa `JOIN`, `CROSS APPLY` u `OUTER APPLY`.

## Procedimientos

### 1. Conectarse, preparar las tres ventanas y tomar una foto inicial de los datos

1. Conéctese por RDP a `65318-SQL-SRV` y abra **SQL Server Management Studio 22**.
2. Conéctese a la instancia local con **Windows Authentication**.
3. Abra tres ventanas con **New Query**. Para reconocerlas, guárdelas como `Sesion_A.sql`, `Sesion_B.sql` y `Monitor.sql` (**File > Save As**); el nombre aparece en la pestaña.
4. En **Sesión A** y en **Sesión B**, ejecute el bloque de reinicio. Lo volverá a usar cada vez que necesite dejar una sesión en estado limpio.

> **Qué hace:** cambia a `AdventureWorks2025`, deshace cualquier transacción abierta, restablece el nivel de aislamiento y la prioridad de deadlock, y muestra el identificador de la sesión.
>
> **Qué leer en el resultado:**
> - `spid`: identificador de la sesión. **Anote el de A y el de B**; los verá en todas las DMV.
> - `open_transactions`: debe ser 0.
> - `isolation_level`: 2 = `READ COMMITTED`.
>
> **Por qué:** los ajustes `SET` (aislamiento, prioridad de deadlock) se conservan en la sesión entre ejecuciones. Sin este reinicio, un escenario podría heredar la configuración del anterior y no reproducirse.

```sql
-- [Reinicio] Ejecutar en Sesión A y en Sesión B
USE AdventureWorks2025;
IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
SET DEADLOCK_PRIORITY NORMAL;
SET LOCK_TIMEOUT -1;
SELECT @@SPID AS spid,
       @@TRANCOUNT AS open_transactions,
       (SELECT transaction_isolation_level
        FROM sys.dm_exec_sessions
        WHERE session_id = @@SPID) AS isolation_level;
```

5. En **Monitor**, guarde la foto inicial de los datos que se usarán. Al final comprobará que no cambiaron.

> **Qué hace:** muestra los valores actuales de los pedidos 43659 y 43660, del producto 707 (Sport-100 Helmet, Red) y de su inventario por ubicación. También confirma que las dos tablas de producción no tienen triggers.
>
> **Qué leer en el resultado:**
> - `Comment` / `RevisionNumber`: comentario del pedido y número de revisión. El trigger `uSalesOrderHeader` incrementa la revisión en cada `UPDATE` del pedido.
> - `ListPrice`: precio de lista del producto.
> - `LocationID` / `Quantity`: ubicación del almacén y unidades disponibles en ella.
> - `triggers_on_production_tables`: debe ser 0. Así los bloqueos del laboratorio son solo los de las sentencias que usted ejecuta.
>
> **Por qué el `INNER JOIN` con `Production.Location`:** el inventario solo guarda `LocationID`; el `JOIN` añade el nombre del almacén.

```sql
-- [Foto inicial] Ejecutar en Monitor
USE AdventureWorks2025;
SELECT SalesOrderID, Comment, RevisionNumber, ModifiedDate
FROM Sales.SalesOrderHeader
WHERE SalesOrderID IN (43659, 43660);

SELECT ProductID, Name, ListPrice, ModifiedDate
FROM Production.Product
WHERE ProductID = 707;

SELECT pi.ProductID, pi.LocationID, l.Name AS LocationName, pi.Quantity, pi.ModifiedDate
FROM Production.ProductInventory AS pi
INNER JOIN Production.Location AS l
    ON l.LocationID = pi.LocationID
WHERE pi.ProductID = 707
ORDER BY pi.LocationID;

SELECT COUNT(*) AS triggers_on_production_tables
FROM sys.triggers
WHERE parent_id IN (OBJECT_ID(N'Production.Product'), OBJECT_ID(N'Production.ProductInventory'));
```

**Resultado esperado:** dos pedidos con `Comment = NULL`, el producto 707 con `ListPrice = 34.99`, entre dos y tres filas de inventario y `triggers_on_production_tables = 0`.

**Verificación:** Anote los SPID de A y B y guarde o copie el resultado de la foto inicial.

### 2. Crear una sesión de Extended Events para capturar bloqueos y deadlocks

> **Qué hace:** crea e inicia la sesión `BlockingMonitor` con dos eventos y un archivo como destino. Después muestra dónde se guarda el archivo.
> - `blocked_process_report`: se genera cuando una sesión lleva bloqueada más tiempo del umbral (procedimiento 3).
> - `xml_deadlock_report`: contiene el **grafo completo** de cada deadlock.
>
> **Qué leer en el resultado:**
> - `session_name` / `started`: la sesión existe y está en ejecución.
> - `file_name`: ruta completa del archivo `.xel`. Como se indica un nombre sin ruta, SQL Server lo guarda en la carpeta `LOG` de la instancia, a la que siempre tiene permiso de escritura.
>
> **Por qué estos eventos y no otros:**
> - `lock_acquired` genera millones de eventos por minuto en una instancia con actividad y puede degradar el rendimiento.
> - `lock_deadlock` solo indica que hubo un deadlock, **sin el grafo**.
> - `xml_deadlock_report` es el evento que permite abrir el diagrama en SSMS.
>
> **Por qué no `C:\SQLData` ni `xp_cmdshell`:** una carpeta inexistente impide crear la sesión, y `xp_cmdshell` está deshabilitado por defecto por seguridad. La carpeta `LOG` evita ambos problemas.
>
> **Por qué `CROSS APPLY` en la consulta de verificación:** `target_data` es texto XML. `CROSS APPLY` convierte ese texto en XML una vez por fila y extrae el atributo `File/@name` con `.value()`, como si fuera una columna más.

```sql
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
```

**Resultado esperado:**

```text
session_name     started                  file_name
BlockingMonitor  2026-...                 C:\Program Files\Microsoft SQL Server\MSSQL17.MSSQLSERVER\MSSQL\Log\BlockingMonitor_0_13...xel
```

La ruta exacta depende de la instalación.

**Verificación:** En Object Explorer, expanda **Management > Extended Events > Sessions** y confirme que `BlockingMonitor` aparece con el icono de sesión en ejecución.

### 3. Configurar el umbral de procesos bloqueados

> **Qué hace:** indica a SQL Server que genere un `blocked_process_report` por cada sesión que lleve bloqueada **5 segundos o más**.
>
> **Qué leer en el resultado:** `run_value = 5` en `blocked process threshold (s)`.
>
> **Por qué:** el valor por defecto (0) desactiva el informe. En producción suelen usarse entre 10 y 30 segundos. Valores menores de 5 generan demasiados eventos, porque el monitor que detecta bloqueos se ejecuta cada 5 segundos aproximadamente.

```sql
-- [Umbral] Ejecutar en Monitor
EXEC sp_configure 'show advanced options', 1;
RECONFIGURE;
EXEC sp_configure 'blocked process threshold', 5;
RECONFIGURE;
EXEC sp_configure 'blocked process threshold';
```

**Resultado esperado:**

```text
name                           minimum  maximum  config_value  run_value
blocked process threshold (s)  0        86400    5             5
```

**Verificación:** `run_value` vale 5.

### 4. Escenario 1: provocar un bloqueo (proceso de revisión de crédito)

La sesión A marca el pedido 43659 como "en revisión" y **no confirma**, igual que una aplicación que abre una transacción y espera a que el usuario pulse "Aceptar". La sesión B intenta modificar el mismo pedido.

**Orden de ejecución:**

| Paso | Ventana | Bloque | Qué debe ocurrir |
| --- | --- | --- | --- |
| 1 | Sesión A | Escenario 1 · A1 | Termina de inmediato: `1 row affected`. La transacción queda **abierta**. |
| 2 | Sesión B | Escenario 1 · B1 | Se queda en **Executing query…** (bloqueada por A). |
| 3 | Monitor | Procedimientos 5, 6 y 7 | Diagnóstico mientras dura el bloqueo. |
| 4 | Sesión A | Escenario 1 · A2 (procedimiento 8) | `ROLLBACK`. B se desbloquea. |

> **Qué hace A1:** abre una transacción y actualiza el comentario del pedido 43659. El `UPDATE` obtiene un bloqueo exclusivo (`X`) sobre la fila (clave del índice clustered `PK_SalesOrderHeader_SalesOrderID`). Como la transacción no termina, el bloqueo se mantiene.
>
> **Por qué:** es la causa más común de bloqueos en producción: una transacción que permanece abierta más de lo necesario.

```sql
-- [Escenario 1 · A1] Ejecutar en Sesión A
BEGIN TRANSACTION;

UPDATE Sales.SalesOrderHeader
SET Comment = N'Revisión de crédito en curso'
WHERE SalesOrderID = 43659;

SELECT @@SPID AS spid, @@TRANCOUNT AS open_transactions;
-- NO confirmar todavía: la transacción queda abierta
```

> **Qué hace B1:** intenta actualizar el mismo pedido. Para modificar la fila, SQL Server pide primero un bloqueo de actualización (`U`), que es incompatible con el `X` de A. La sesión queda en espera con el tipo `LCK_M_U`.
>
> **Por qué:** reproduce lo que ve el usuario: la pantalla "se congela" sin ningún error.

```sql
-- [Escenario 1 · B1] Ejecutar en Sesión B
BEGIN TRANSACTION;

UPDATE Sales.SalesOrderHeader
SET Comment = N'Dirección de envío corregida'
WHERE SalesOrderID = 43659;

SELECT N'B1 completado' AS resultado;
```

**Resultado esperado:** la Sesión A muestra `(1 row affected)` y una fila con `open_transactions = 1`. La Sesión B se queda en **Executing query…**, sin resultados.

**Verificación:** el reloj de ejecución de la barra de estado de la Sesión B sigue avanzando. **No la cancele.** Continúe con el procedimiento 5 desde Monitor.

### 5. Identificar la cadena de bloqueo con DMV

> **Qué hace:** dos consultas.
> 1. Lista cada solicitud bloqueada con la sesión que la bloquea, el tipo de espera, el recurso y el texto de ambas.
> 2. Identifica el **head blocker**: la sesión que bloquea a otras sin estar bloqueada ella misma. Es a la que hay que atender.
>
> **Qué leer en el resultado:**
> - `blocked_session_id` / `blocking_session_id`: quién espera a quién (B espera a A).
> - `wait_type`: `LCK_M_U` (B pide un bloqueo de actualización).
> - `wait_s`: segundos de espera. Aumenta en cada ejecución.
> - `wait_resource`: `KEY: <db_id>:<hobt_id> (<hash>)`, la fila concreta.
> - `blocking_status = sleeping` y `blocking_open_tran = 1`: A **no está ejecutando nada**, pero tiene una transacción abierta. Es la firma de una transacción olvidada.
> - `idle_s`: segundos que lleva A sin enviar comandos.
>
> **Por qué `CROSS APPLY` con `dm_exec_sql_text(r.sql_handle)`:** la sesión bloqueada tiene una solicitud activa con `sql_handle`; `CROSS APPLY` llama a la función por cada solicitud para obtener su texto.
>
> **Por qué `OUTER APPLY` con `most_recent_sql_handle`:** la sesión bloqueadora está inactiva y **no tiene solicitud** en `dm_exec_requests`. Su último comando se obtiene de `dm_exec_connections`. Se usa `OUTER` para no perder la fila si ese dato no existe.
>
> **Por qué `NOT EXISTS` en la segunda consulta:** el head blocker es quien bloquea a otros (`EXISTS`) **y** no espera a nadie (`NOT EXISTS`).

```sql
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
```

**Resultado esperado:**

```text
blocked_session_id blocking_session_id wait_type wait_s wait_resource           database_name      blocking_status blocking_open_tran
<SPID B>           <SPID A>            LCK_M_U   23.4   KEY: 5:7205759...(...)  AdventureWorks2025 sleeping        1

head_blocker status   open_transaction_count idle_s
<SPID A>     sleeping 1                      30
```

**Verificación:** `blocking_session_id` coincide con el SPID que anotó para la Sesión A y `wait_s` aumenta si repite la consulta.

### 6. Examinar los bloqueos con sys.dm_tran_locks

> **Qué hace:** lista los bloqueos que tienen o piden las sesiones A y B en `AdventureWorks2025`, con la tabla y el índice de cada recurso.
>
> **Qué leer en el resultado:**
> - `resource_type`: nivel del bloqueo. `OBJECT` es la tabla, `PAGE` la página y `KEY` la fila de un índice.
> - `request_mode`:
>   - `IX` (intención exclusiva) en tabla y página.
>   - `X` (exclusivo) en la fila modificada por A.
>   - `U` (actualización) pedido por B.
> - `request_status`: `GRANT` (concedido) o `WAIT` (en espera).
> - `wait_duration_ms` / `blocking_session_id`: solo aparecen en la fila que espera.
>
> **Por qué los bloqueos de intención (`IX`):** SQL Server marca la tabla y la página para indicar que, más abajo, hay una fila bloqueada. Así detecta conflictos con quien quiera bloquear la tabla entera sin revisar fila por fila.
>
> **Por qué `LEFT JOIN` con `sys.partitions` y `sys.indexes`:** en los recursos `KEY` y `PAGE`, `resource_associated_entity_id` es un `hobt_id` (un índice o heap concreto). `sys.partitions` lo traduce a `object_id` e `index_id`, y `sys.indexes` da el nombre del índice. Es `LEFT` porque los recursos `OBJECT` y `DATABASE` no tienen partición asociada.
>
> **Por qué `LEFT JOIN` con `dm_os_waiting_tasks` por `resource_address = lock_owner_address`:** une **cada solicitud de bloqueo en espera** con su tarea. Unir solo por `session_id` repetiría la espera en todas las filas de la sesión.

```sql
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
```

**Resultado esperado** (A y B, simplificado):

```text
session_id resource_type object_name             index_name                        request_mode request_status wait_duration_ms blocking_session_id
<A>        KEY           Sales.SalesOrderHeader  PK_SalesOrderHeader_SalesOrderID  X            GRANT          NULL             NULL
<A>        OBJECT        Sales.SalesOrderHeader  NULL                              IX           GRANT          NULL             NULL
<A>        PAGE          Sales.SalesOrderHeader  PK_SalesOrderHeader_SalesOrderID  IX           GRANT          NULL             NULL
<B>        KEY           Sales.SalesOrderHeader  PK_SalesOrderHeader_SalesOrderID  U            WAIT           41234            <A>
<B>        OBJECT        Sales.SalesOrderHeader  NULL                              IX           GRANT          NULL             NULL
<B>        PAGE          Sales.SalesOrderHeader  PK_SalesOrderHeader_SalesOrderID  IU           GRANT          NULL             NULL
```

**Verificación:** la fila `KEY` de A está en `GRANT` con modo `X`, y la de B en `WAIT` con modo `U`, sobre el mismo `resource_description`.

### 7. Leer el blocked process report capturado por Extended Events

Espere a que la Sesión B lleve **al menos 15 segundos** bloqueada. Así se habrán generado uno o dos informes.

> **Qué hace:** lee el archivo de la sesión `BlockingMonitor` y extrae de cada `blocked_process_report` los datos clave del XML.
>
> **Qué leer en el resultado:**
> - `event_time_utc`: cuándo se generó el informe, en UTC.
> - `blocked_ms`: tiempo que llevaba bloqueada la sesión.
> - `blocked_spid` / `blocking_spid`: SPID de B y de A.
> - `lock_mode`: modo pedido (`U`).
> - `wait_resource`: recurso.
> - `blocked_sql` / `blocking_sql`: texto (`inputbuf`) de cada sesión.
> - `report_xml`: informe completo. Haga clic para verlo.
>
> **Por qué:** las DMV del procedimiento 5 solo muestran el **presente**. El `blocked_process_report` queda guardado y permite analizar bloqueos de madrugada o de ayer. Se lee el XML porque el texto útil está en `blocked-process` y `blocking-process`, no en las acciones del evento, que pertenecen al proceso del sistema que genera el informe.
>
> **Por qué el nombre de archivo sin ruta:** `sys.fn_xe_file_target_read_file` busca los nombres relativos en la carpeta `LOG` de la instancia, la misma donde los guardó la sesión.
>
> **Por qué `CROSS APPLY (SELECT CAST(... AS xml))`:** convierte `event_data` (texto) en XML **una sola vez** por fila y le da un nombre (`x.event_xml`) que se reutiliza en todas las columnas.

```sql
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
```

**Resultado esperado:** una o más filas, una por cada ciclo de 5 segundos en que B siguió bloqueada.

```text
event_time_utc  blocked_ms blocked_spid blocking_spid lock_mode wait_resource       blocked_sql                          blocking_sql
2026-...        10123      <B>          <A>           U         KEY: 5:72057594...  ... SET Comment = N'Dirección ...    ... SET Comment = N'Revisión ...
2026-...        5087       <B>          <A>           U         KEY: 5:72057594...  ...                                  ...
```

**Verificación:** `blocked_spid` y `blocking_spid` coinciden con los SPID de B y A.

### 8. Resolver el bloqueo

En un caso real, la solución es que la aplicación **termine la transacción**. `KILL <spid>` es el último recurso: deshace todo el trabajo de esa sesión y el usuario lo pierde.

| Paso | Ventana | Bloque | Qué debe ocurrir |
| --- | --- | --- | --- |
| 1 | Sesión A | Escenario 1 · A2 | `ROLLBACK`. |
| 2 | Sesión B | (observar) | B1 termina sola: `1 row affected` y `B1 completado`. |
| 3 | Sesión B | Escenario 1 · B2 | `ROLLBACK`. |

> **Qué hace A2:** deshace la transacción de A, libera su bloqueo `X` y SQL Server concede de inmediato el bloqueo que esperaba B.
>
> **Por qué `ROLLBACK` y no `COMMIT`:** para no modificar los datos de AdventureWorks. Para liberar bloqueos, ambos tienen el mismo efecto.

```sql
-- [Escenario 1 · A2] Ejecutar en Sesión A
ROLLBACK TRANSACTION;
SELECT @@TRANCOUNT AS open_transactions;
```

> **Qué hace B2:** deshace la transacción de B, que quedó abierta cuando su `UPDATE` terminó.

```sql
-- [Escenario 1 · B2] Ejecutar en Sesión B
ROLLBACK TRANSACTION;
SELECT @@TRANCOUNT AS open_transactions;
```

**Resultado esperado:** en A, `open_transactions = 0`. B1 termina por sí solo con `(1 row affected)` y `B1 completado`. Tras B2, `open_transactions = 0` en B.

**Verificación:** en Monitor, la primera consulta del procedimiento 5 ya no devuelve filas.

### 9. Escenario 2: deadlock por orden de acceso inverso (garantizado)

- **Recepción de inventario (Sesión A):** actualiza primero `Production.ProductInventory` y después `Production.Product`.
- **Actualización de precios (Sesión B):** lo hace en el orden contrario.

Si ambos procesos coinciden en el tiempo, cada uno retiene la fila que el otro necesita. Ninguno puede avanzar: es un **deadlock**. SQL Server lo detecta (en unos 5 segundos) y cancela a uno de los dos, la **víctima**, con el error `1205`.

**Orden de ejecución** (ejecute antes **[Reinicio]** en A y B):

| Paso | Ventana | Bloque | Qué debe ocurrir |
| --- | --- | --- | --- |
| 1 | Sesión A | Escenario 2 · A1 | Termina: inventario del producto 707 bloqueado por A. |
| 2 | Sesión B | Escenario 2 · B1 | Termina: producto 707 bloqueado por B. |
| 3 | Sesión A | Escenario 2 · A2 | Se queda en **Executing query…** (espera el producto que tiene B). |
| 4 | Sesión B | Escenario 2 · B2 | Cierra el ciclo. En unos 5 segundos, B recibe **Msg 1205** y A termina. |
| 5 | Sesión A | Escenario 2 · A3 | `ROLLBACK` de la superviviente. |

> **Qué hace A1:** suma 10 unidades al inventario del producto 707 en todas sus ubicaciones. Deja bloqueos `X` sobre esas filas de `ProductInventory`.

```sql
-- [Escenario 2 · A1] Ejecutar en Sesión A
BEGIN TRANSACTION;

UPDATE Production.ProductInventory
SET Quantity = Quantity + 10,
    ModifiedDate = SYSDATETIME()
WHERE ProductID = 707;

SELECT N'A1: inventario del producto 707 bloqueado' AS paso;
```

> **Qué hace B1:** fija una prioridad de deadlock baja y sube un 5 % el precio del producto 707. Deja un bloqueo `X` sobre esa fila de `Product`.
>
> **Por qué `SET DEADLOCK_PRIORITY LOW`:** SQL Server elige como víctima a la sesión de menor prioridad. Con prioridades iguales elige la más barata de deshacer. Fijar `LOW` en B hace que el resultado sea **predecible**: B siempre será la víctima. En producción se usa para que los procesos menos críticos (por ejemplo, informes) cedan ante los críticos.

```sql
-- [Escenario 2 · B1] Ejecutar en Sesión B
SET DEADLOCK_PRIORITY LOW;
BEGIN TRANSACTION;

UPDATE Production.Product
SET ListPrice = ListPrice * 1.05,
    ModifiedDate = SYSDATETIME()
WHERE ProductID = 707;

SELECT N'B1: producto 707 bloqueado' AS paso;
```

> **Qué hace A2:** la recepción intenta actualizar la ficha del producto. Necesita la fila que retiene B y queda **en espera**. En este momento solo hay un bloqueo normal (A espera a B).

```sql
-- [Escenario 2 · A2] Ejecutar en Sesión A  (se quedará esperando)
UPDATE Production.Product
SET ModifiedDate = SYSDATETIME()
WHERE ProductID = 707;

SELECT N'A2: producto actualizado' AS paso;
```

> **Qué hace B2:** la actualización de precios intenta marcar el inventario como revisado. Necesita las filas que retiene A, y A espera a B. El ciclo A → B → A está cerrado. El monitor de deadlocks lo detecta y cancela a B.
>
> **Qué leer en el resultado:** en B, `Msg 1205` (víctima): su transacción se deshizo por completo. En A, el `UPDATE` de A2 termina solo.

```sql
-- [Escenario 2 · B2] Ejecutar en Sesión B  (provoca el deadlock)
UPDATE Production.ProductInventory
SET ModifiedDate = SYSDATETIME()
WHERE ProductID = 707;

SELECT N'B2: inventario actualizado' AS paso;
```

> **Qué hace A3:** deshace la transacción de la superviviente.

```sql
-- [Escenario 2 · A3] Ejecutar en Sesión A
ROLLBACK TRANSACTION;
SELECT @@TRANCOUNT AS open_transactions;
```

**Resultado esperado:**

```text
Sesión B (víctima):
Msg 1205, Level 13, State 51, Line 2
Transaction (Process ID <B>) was deadlocked on lock resources with another process
and has been chosen as the deadlock victim. Rerun the transaction.

Sesión A (superviviente), A2 termina por sí sola:
(1 row affected)
paso
A2: producto actualizado
```

**Verificación:** B muestra el error `1205` y A muestra `A2: producto actualizado`. En B, `SELECT @@TRANCOUNT;` devuelve 0: la víctima ya no tiene transacción.

### 10. Analizar el grafo del deadlock

> **Qué hace:** recupera de la sesión `BlockingMonitor` cada `xml_deadlock_report` con su grafo en XML.
>
> **Qué leer en el resultado:**
> - `event_time_utc`: momento del deadlock.
> - `victim_process`: identificador interno del proceso víctima dentro del grafo.
> - `deadlock_graph`: el XML con `<process-list>` (los procesos y su último comando) y `<resource-list>` (los recursos, quién los tiene y quién los pide).
>
> **Por qué `.query()` y no `.value()`:** `.value()` devuelve un escalar; `.query()` devuelve un fragmento XML. Lo necesitamos completo para guardarlo como `.xdl`.

```sql
-- [Diagnóstico · grafo de deadlock] Ejecutar en Monitor
SELECT f.timestamp_utc AS event_time_utc,
       x.event_xml.value('(event/data[@name="xml_report"]/value/deadlock/victim-list/victimProcess/@id)[1]', 'nvarchar(50)') AS victim_process,
       x.event_xml.query('(event/data[@name="xml_report"]/value/deadlock)[1]') AS deadlock_graph
FROM sys.fn_xe_file_target_read_file(N'BlockingMonitor*.xel', NULL, NULL, NULL) AS f
CROSS APPLY (SELECT CAST(f.event_data AS xml)) AS x(event_xml)
WHERE f.object_name = N'xml_deadlock_report'
ORDER BY f.timestamp_utc DESC;
```

Para ver el diagrama:

1. Haga clic en el valor de `deadlock_graph`. SSMS lo abre en una pestaña XML.
2. Seleccione **File > Save … As**, cambie el tipo a **All Files** y guárdelo como `deadlock_escenario2.xdl`.
3. Abra el archivo con **File > Open > File**. SSMS dibuja el grafo.
4. Como alternativa, en **Management > Extended Events > Sessions > BlockingMonitor**, haga clic derecho en `package0.event_file` y elija **View Target Data**. Seleccione el evento `xml_deadlock_report` y abra la pestaña **Deadlock**.

> **Alternativa sin configuración:** la sesión `system_health`, activa por defecto en toda instancia, también guarda cada `xml_deadlock_report`. Si no había una sesión propia cuando ocurrió el deadlock, búsquelo así:
>
> ```sql
> -- [Diagnóstico · system_health] Ejecutar en Monitor (opcional)
> SELECT f.timestamp_utc,
>        CAST(f.event_data AS xml).query('(event/data[@name="xml_report"]/value/deadlock)[1]') AS deadlock_graph
> FROM sys.fn_xe_file_target_read_file(N'system_health*.xel', NULL, NULL, NULL) AS f
> WHERE f.object_name = N'xml_deadlock_report'
> ORDER BY f.timestamp_utc DESC;
> ```

**Resultado esperado.** El diagrama muestra:

- **Dos óvalos (procesos).** El de B aparece tachado con una **X**: es la víctima. Al pasar el cursor se ve su último comando.
- **Dos rectángulos (recursos)**, ambos `Key Lock`:
  - en `Production.Product`, índice `PK_Product_ProductID`;
  - en `Production.ProductInventory`, índice `PK_ProductInventory_ProductID_LocationID`.
- **Flechas que forman un ciclo.** "Owner Mode: X" va del recurso al proceso que lo tiene; "Request Mode: U" va del proceso al recurso que pide.

**Verificación:** identifique en el grafo el ciclo: A tiene el inventario y pide el producto; B tiene el producto y pide el inventario.

### 11. Solución del deadlock 1: acceder a las tablas en el mismo orden

Los dos procesos acceden ahora a las tablas en el **mismo orden**: primero `ProductInventory` y después `Product`. Con un orden único no puede formarse un ciclo; como mucho, un proceso **espera** al otro.

**Orden de ejecución** (ejecute antes **[Reinicio]** en A y B):

| Paso | Ventana | Bloque | Qué debe ocurrir |
| --- | --- | --- | --- |
| 1 | Sesión A | Solución 1 · A1 | Termina: inventario bloqueado por A. |
| 2 | Sesión B | Solución 1 · B1 | Se queda en **Executing query…** desde su **primera** sentencia. |
| 3 | Sesión A | Solución 1 · A2 | Termina: actualiza el producto y hace `ROLLBACK`. |
| 4 | Sesión B | (observar) | B1 termina sola. **Sin error 1205.** |
| 5 | Sesión B | Solución 1 · B2 | `ROLLBACK`. |

> **Qué hace A1:** la recepción bloquea primero el inventario, igual que antes.

```sql
-- [Solución 1 · A1] Ejecutar en Sesión A
BEGIN TRANSACTION;

UPDATE Production.ProductInventory
SET Quantity = Quantity + 10,
    ModifiedDate = SYSDATETIME()
WHERE ProductID = 707;

SELECT N'A1: inventario bloqueado' AS paso;
```

> **Qué hace B1:** la actualización de precios, **reescrita**, empieza también por el inventario. Espera a A desde el principio, **sin haber bloqueado nada todavía**, así que no puede cerrar ningún ciclo.
>
> **Por qué:** es la regla de diseño más eficaz contra los deadlocks: todas las transacciones que tocan las mismas tablas deben hacerlo en el mismo orden.

```sql
-- [Solución 1 · B1] Ejecutar en Sesión B  (se quedará esperando)
BEGIN TRANSACTION;

UPDATE Production.ProductInventory
SET ModifiedDate = SYSDATETIME()
WHERE ProductID = 707;

UPDATE Production.Product
SET ListPrice = ListPrice * 1.05,
    ModifiedDate = SYSDATETIME()
WHERE ProductID = 707;

SELECT N'B1: inventario y precio actualizados' AS paso;
```

> **Qué hace A2:** la recepción termina su trabajo (producto) y deshace la transacción. Al liberar sus bloqueos, B continúa.

```sql
-- [Solución 1 · A2] Ejecutar en Sesión A
UPDATE Production.Product
SET ModifiedDate = SYSDATETIME()
WHERE ProductID = 707;

ROLLBACK TRANSACTION;
SELECT N'A2: producto actualizado y transacción deshecha' AS paso;
```

```sql
-- [Solución 1 · B2] Ejecutar en Sesión B
ROLLBACK TRANSACTION;
SELECT @@TRANCOUNT AS open_transactions;
```

**Resultado esperado:** B1 permanece en espera hasta que se ejecuta A2. Después termina con `B1: inventario y precio actualizados`, **sin** `Msg 1205`.

**Verificación:** repita en Monitor la consulta del procedimiento 10. Solo debe aparecer el deadlock del escenario 2, ninguno nuevo.

### 12. Escenario 3: deadlock por conversión con REPEATABLE READ (garantizado)

Dos vendedores reservan stock del mismo producto al mismo tiempo. El proceso **lee** el stock y, si hay suficiente, lo **descuenta**. Para que nadie cambie el stock entre la lectura y la actualización, el desarrollador usó `REPEATABLE READ`, que mantiene los bloqueos de lectura (`S`) hasta el final de la transacción.

El problema: los bloqueos `S` son **compatibles entre sí**, así que ambos vendedores leen. Después, cada uno necesita convertir su bloqueo para escribir y espera a que el otro suelte su `S`. Es un **deadlock por conversión**.

**Orden de ejecución** (ejecute antes **[Reinicio]** en A y B):

| Paso | Ventana | Bloque | Qué debe ocurrir |
| --- | --- | --- | --- |
| 1 | Sesión A | Escenario 3 · A1 | Devuelve el stock. A retiene bloqueos `S`. |
| 2 | Sesión B | Escenario 3 · B1 | Devuelve el stock. B también retiene bloqueos `S` (son compatibles). |
| 3 | Sesión A | Escenario 3 · A2 | Se queda en **Executing query…** (necesita `X` y B tiene `S`). |
| 4 | Sesión B | Escenario 3 · B2 | Cierra el ciclo. En unos 5 segundos, B recibe **Msg 1205** y A termina. |
| 5 | Sesión A | Escenario 3 · A3 | `ROLLBACK`. |

> **Qué hace A1:** con `REPEATABLE READ`, lee el stock del producto 707 y **conserva** los bloqueos `S` sobre esas filas.
>
> **Qué leer en el resultado:** `Quantity` por ubicación, el dato que usará el vendedor para decidir.

```sql
-- [Escenario 3 · A1] Ejecutar en Sesión A
SET TRANSACTION ISOLATION LEVEL REPEATABLE READ;
BEGIN TRANSACTION;

SELECT ProductID, LocationID, Quantity
FROM Production.ProductInventory
WHERE ProductID = 707;
```

> **Qué hace B1:** el segundo vendedor lee lo mismo. Prioridad baja para que B sea la víctima.

```sql
-- [Escenario 3 · B1] Ejecutar en Sesión B
SET DEADLOCK_PRIORITY LOW;
SET TRANSACTION ISOLATION LEVEL REPEATABLE READ;
BEGIN TRANSACTION;

SELECT ProductID, LocationID, Quantity
FROM Production.ProductInventory
WHERE ProductID = 707;
```

> **Qué hace A2:** A reserva una unidad. Obtiene un bloqueo `U`, compatible con el `S` de B, pero para escribir necesita `X`, que es incompatible con el `S` de B. **Espera.**

```sql
-- [Escenario 3 · A2] Ejecutar en Sesión A  (se quedará esperando)
UPDATE Production.ProductInventory
SET Quantity = Quantity - 1
WHERE ProductID = 707;

SELECT N'A2: stock reservado' AS paso;
```

> **Qué hace B2:** B intenta reservar. Necesita `U` y A ya tiene `U`, que es incompatible. B espera a A y A espera a B: deadlock.

```sql
-- [Escenario 3 · B2] Ejecutar en Sesión B  (provoca el deadlock)
UPDATE Production.ProductInventory
SET Quantity = Quantity - 1
WHERE ProductID = 707;

SELECT N'B2: stock reservado' AS paso;
```

```sql
-- [Escenario 3 · A3] Ejecutar en Sesión A
ROLLBACK TRANSACTION;
SELECT @@TRANCOUNT AS open_transactions;
```

**Resultado esperado:** B recibe `Msg 1205` y A muestra `A2: stock reservado`.

**Verificación:** ejecute la consulta del procedimiento 10. Aparece un deadlock nuevo con un solo recurso: las filas de `PK_ProductInventory_ProductID_LocationID`. Ambos procesos tienen un bloqueo sobre el mismo recurso y piden otro incompatible (`S`/`U` → `X`/`U`). Esa es la firma de un deadlock por conversión.

### 13. Solución del deadlock 2: leer con UPDLOCK

La lectura se hace con la sugerencia `WITH (UPDLOCK)`, que toma bloqueos de **actualización** (`U`) desde el principio. Un `U` es compatible con lectores normales, pero **no con otro `U`**: el segundo vendedor espera en la **lectura**, antes de retener nada, y no puede formarse un ciclo.

**Orden de ejecución** (ejecute antes **[Reinicio]** en A y B):

| Paso | Ventana | Bloque | Qué debe ocurrir |
| --- | --- | --- | --- |
| 1 | Sesión A | Solución 2 · A1 | Devuelve el stock. A retiene bloqueos `U`. |
| 2 | Sesión B | Solución 2 · B1 | Se queda en **Executing query…** en la lectura. |
| 3 | Sesión A | Solución 2 · A2 | Reserva y hace `ROLLBACK`. |
| 4 | Sesión B | (observar) | B1 termina sola y devuelve el stock. **Sin error 1205.** |
| 5 | Sesión B | Solución 2 · B2 | Reserva y hace `ROLLBACK`. |

> **Qué hace A1:** lee el stock con `UPDLOCK`: "leo esto porque lo voy a modificar".
>
> **Por qué se mantiene `REPEATABLE READ`:** para demostrar que el único cambio necesario es la sugerencia de bloqueo. Los bloqueos `U` de `UPDLOCK` se conservan hasta el final de la transacción con cualquier nivel de aislamiento.

```sql
-- [Solución 2 · A1] Ejecutar en Sesión A
SET TRANSACTION ISOLATION LEVEL REPEATABLE READ;
BEGIN TRANSACTION;

SELECT ProductID, LocationID, Quantity
FROM Production.ProductInventory WITH (UPDLOCK)
WHERE ProductID = 707;
```

> **Qué hace B1:** el segundo vendedor también lee con `UPDLOCK`. Como A ya tiene `U`, B espera **aquí**, sin bloqueos retenidos sobre esas filas.

```sql
-- [Solución 2 · B1] Ejecutar en Sesión B  (se quedará esperando)
SET TRANSACTION ISOLATION LEVEL REPEATABLE READ;
BEGIN TRANSACTION;

SELECT ProductID, LocationID, Quantity
FROM Production.ProductInventory WITH (UPDLOCK)
WHERE ProductID = 707;
```

> **Qué hace A2:** A convierte `U` en `X` sin conflicto, actualiza y deshace la transacción. B recibe entonces su lectura.

```sql
-- [Solución 2 · A2] Ejecutar en Sesión A
UPDATE Production.ProductInventory
SET Quantity = Quantity - 1
WHERE ProductID = 707;

ROLLBACK TRANSACTION;
SELECT N'A2: stock reservado y transacción deshecha' AS paso;
```

```sql
-- [Solución 2 · B2] Ejecutar en Sesión B
UPDATE Production.ProductInventory
SET Quantity = Quantity - 1
WHERE ProductID = 707;

ROLLBACK TRANSACTION;
SELECT N'B2: stock reservado y transacción deshecha' AS paso;
```

**Resultado esperado:** B1 espera hasta que se ejecuta A2 y después devuelve las filas de stock. B2 termina con su mensaje. No hay ningún `Msg 1205`.

**Verificación:** la consulta del procedimiento 10 sigue mostrando solo los dos deadlocks anteriores.

### 14. Lectores frente a escritores: READ COMMITTED frente a READ COMMITTED SNAPSHOT

Con `READ COMMITTED` (el nivel por defecto), una **lectura** espera si la fila tiene un bloqueo `X` de otra transacción. Con `READ_COMMITTED_SNAPSHOT` (RCSI), el lector recibe la **última versión confirmada** de la fila desde el almacén de versiones, sin esperar.

**Parte 1: con READ COMMITTED (ejecute antes [Reinicio] en A y B).**

| Paso | Ventana | Bloque | Qué debe ocurrir |
| --- | --- | --- | --- |
| 1 | Sesión A | Aislamiento · A1 | Actualiza el pedido 43660 sin confirmar. |
| 2 | Sesión B | Aislamiento · B1 | Se queda en **Executing query…** (`LCK_M_S`). |
| 3 | Sesión A | Aislamiento · A2 | `ROLLBACK`. B1 termina y muestra `Comment = NULL`. |

> **Qué hace A1:** el proceso de crédito modifica el pedido 43660 y deja la transacción abierta.

```sql
-- [Aislamiento · A1] Ejecutar en Sesión A
BEGIN TRANSACTION;

UPDATE Sales.SalesOrderHeader
SET Comment = N'Pedido en revisión'
WHERE SalesOrderID = 43660;

SELECT N'A1: pedido 43660 modificado sin confirmar' AS paso;
```

> **Qué hace B1:** un informe lee el mismo pedido.
>
> **Qué leer en el resultado:**
> - Con READ COMMITTED: el informe espera (`LCK_M_S`) y, tras el rollback de A, muestra los datos confirmados.
> - Con RCSI (parte 2): termina al instante con la versión anterior.

```sql
-- [Aislamiento · B1] Ejecutar en Sesión B
SELECT SalesOrderID, Comment, RevisionNumber, Status
FROM Sales.SalesOrderHeader
WHERE SalesOrderID = 43660;
```

```sql
-- [Aislamiento · A2] Ejecutar en Sesión A
ROLLBACK TRANSACTION;
SELECT @@TRANCOUNT AS open_transactions;
```

**Parte 2: activar RCSI y repetir.**

> **Qué hace:** activa `READ_COMMITTED_SNAPSHOT` en `AdventureWorks2025` y muestra el estado de las opciones de versionado.
>
> **Qué leer en el resultado:**
> - `is_read_committed_snapshot_on = 1`: RCSI activo.
> - `snapshot_isolation_state_desc = OFF`: el nivel `SNAPSHOT` es **otra opción distinta**. RCSI no lo activa.
>
> **Por qué `USE master` y `WITH ROLLBACK IMMEDIATE`:** el cambio necesita que no haya transacciones activas en la base. `ROLLBACK IMMEDIATE` deshace las que haya, en lugar de esperar indefinidamente. Ejecútelo después de comprobar que A y B no tienen transacciones abiertas (`[Reinicio]`).

```sql
-- [RCSI · activar] Ejecutar en Monitor
USE master;
ALTER DATABASE AdventureWorks2025 SET READ_COMMITTED_SNAPSHOT ON WITH ROLLBACK IMMEDIATE;

SELECT name, is_read_committed_snapshot_on, snapshot_isolation_state_desc
FROM sys.databases
WHERE name = N'AdventureWorks2025';
```

Repita los bloques **Aislamiento · A1** y **Aislamiento · B1**, en ese orden, **sin** ejecutar A2 todavía.

**Resultado esperado:**

```text
name                is_read_committed_snapshot_on  snapshot_isolation_state_desc
AdventureWorks2025  1                              OFF

Parte 1 (READ COMMITTED): B1 espera; tras A2 muestra Comment = NULL.
Parte 2 (RCSI): B1 termina al instante y muestra Comment = NULL, el valor confirmado,
aunque A tiene sin confirmar 'Pedido en revisión'.
```

**Verificación:** en la parte 2, B1 termina **sin esperar** mientras A sigue con la transacción abierta. **No ejecute A2 todavía**: el procedimiento 15 necesita esa transacción abierta.

### 15. Analizar el almacén de versiones

Mantenga abierta la transacción de **Aislamiento · A1** de la parte 2.

> **Qué hace:** muestra cuánto espacio ocupan las versiones de filas que genera `AdventureWorks2025` y qué transacciones las mantienen vivas.
>
> **Qué leer en el resultado:**
> - `reserved_space_kb` (`sys.dm_tran_version_store_space_usage`): espacio que ocupan en `tempdb` las versiones de **esta base**.
> - `Version Store Size (KB)`: tamaño total del almacén de versiones de **toda la instancia**. El contador no se desglosa por base.
> - `transaction_sequence_num` / `elapsed_time_seconds` (`sys.dm_tran_active_snapshot_database_transactions`): transacciones activas que usan versionado y cuánto tiempo llevan abiertas. Una transacción larga impide limpiar las versiones y hace crecer `tempdb`.
>
> **Por qué:** RCSI elimina los bloqueos entre lectores y escritores, pero traslada el costo a `tempdb`. Antes de activarlo en producción hay que dimensionar `tempdb` y vigilar las transacciones largas. Con **Accelerated Database Recovery** (ADR) activo, las versiones se guardan en la propia base (Persistent Version Store) en lugar de `tempdb`.
>
> **Por qué `INNER JOIN` con `sys.dm_exec_sessions`:** añade el login y el estado de la sesión dueña de cada transacción con versionado.

```sql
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
```

**Resultado esperado:** `reserved_space_kb` mayor que 0, del orden de decenas de KB, y `Version Store Size (KB)` mayor que 0. La tercera consulta puede devolver la sesión A, o ninguna fila si `elapsed_time_seconds` todavía no se ha actualizado. Los valores exactos varían.

Para terminar, ejecute **Aislamiento · A2** en la Sesión A.

**Verificación:** después de A2 y de unos segundos, el espacio de versiones de `AdventureWorks2025` vuelve a 0 o casi 0. La limpieza del almacén de versiones se ejecuta aproximadamente cada minuto.

### 16. Limpiar el entorno del laboratorio

1. Ejecute **[Reinicio]** en la Sesión A y en la Sesión B. Así no queda ninguna transacción abierta.
2. En **Monitor**, ejecute el script de limpieza.

> **Qué hace:**
> 1. Detiene y elimina la sesión `BlockingMonitor`.
> 2. Restablece `blocked process threshold` a 0.
> 3. Desactiva RCSI en `AdventureWorks2025`.
> 4. Repite la foto de datos del procedimiento 1 para comprobar que nada cambió.
>
> **Qué leer en el resultado:**
> - `xe_session_exists = 0`.
> - `blocked_process_threshold = 0`.
> - `rcsi = 0`.
> - Los datos de pedidos, producto e inventario, idénticos a la foto inicial: `Comment = NULL` y `ListPrice = 34.99`.
>
> **Por qué:** el umbral de procesos bloqueados y RCSI son configuraciones de instancia y de base que afectan a todos los usuarios. Hay que devolverlas a su estado original.
>
> Los archivos `BlockingMonitor*.xel` quedan en la carpeta `LOG` de la instancia (procedimiento 2). Puede borrarlos manualmente desde el Explorador de Windows o conservarlos como evidencia.

```sql
-- [Limpieza] Ejecutar en Monitor
IF EXISTS (SELECT 1 FROM sys.dm_xe_sessions WHERE name = N'BlockingMonitor')
    ALTER EVENT SESSION [BlockingMonitor] ON SERVER STATE = STOP;
IF EXISTS (SELECT 1 FROM sys.server_event_sessions WHERE name = N'BlockingMonitor')
    DROP EVENT SESSION [BlockingMonitor] ON SERVER;
GO
EXEC sp_configure 'blocked process threshold', 0;
RECONFIGURE;
GO
USE master;
ALTER DATABASE AdventureWorks2025 SET READ_COMMITTED_SNAPSHOT OFF WITH ROLLBACK IMMEDIATE;
GO
-- Verificación de configuración
SELECT (SELECT COUNT(*) FROM sys.server_event_sessions WHERE name = N'BlockingMonitor') AS xe_session_exists,
       (SELECT CAST(value_in_use AS int) FROM sys.configurations
        WHERE name = N'blocked process threshold (s)')                                  AS blocked_process_threshold,
       (SELECT CAST(is_read_committed_snapshot_on AS int) FROM sys.databases
        WHERE name = N'AdventureWorks2025')                                              AS rcsi;
GO
-- Verificación de datos: compare con la foto inicial del procedimiento 1
USE AdventureWorks2025;
SELECT SalesOrderID, Comment, RevisionNumber, ModifiedDate
FROM Sales.SalesOrderHeader
WHERE SalesOrderID IN (43659, 43660);

SELECT ProductID, Name, ListPrice, ModifiedDate
FROM Production.Product
WHERE ProductID = 707;

SELECT ProductID, LocationID, Quantity, ModifiedDate
FROM Production.ProductInventory
WHERE ProductID = 707
ORDER BY LocationID;
```

**Resultado esperado:**

```text
xe_session_exists blocked_process_threshold rcsi
0                 0                         0
```

Los valores de `Comment`, `RevisionNumber`, `ListPrice`, `Quantity` y `ModifiedDate` coinciden con la foto del procedimiento 1.

**Verificación:** cierre las tres ventanas de consulta sin guardar cambios en `AdventureWorks2025`.

## Conclusiones del laboratorio

- Un **bloqueo** es normal y temporal: una transacción espera a otra. Se vuelve un problema cuando las transacciones son largas o quedan abiertas (`sleeping` con `open_transaction_count > 0`).
- Un **deadlock** es un ciclo de esperas que nunca se resolvería solo. SQL Server lo rompe eligiendo una víctima (`1205`). La aplicación debe **capturar el error 1205 y reintentar** la transacción.
- Prevención de deadlocks:
  1. Acceder a las tablas **siempre en el mismo orden**.
  2. Leer con `UPDLOCK` cuando se lee para modificar después.
  3. Mantener las transacciones **cortas**, sin esperar a usuarios dentro de ellas.
  4. Tener **índices** que limiten las filas bloqueadas.
  5. Usar **RCSI** para que las lecturas no bloqueen ni sean bloqueadas.
- `DEADLOCK_PRIORITY` decide **quién** cede, no evita el deadlock.
- **Evidencias:**
  - DMV (`dm_exec_requests`, `dm_tran_locks`) para el presente.
  - `blocked_process_report` para bloqueos largos pasados.
  - `xml_deadlock_report` (en una sesión propia o en `system_health`) para el grafo.

## Solución de problemas

| Síntoma | Causa probable | Solución |
| --- | --- | --- |
| B no se queda esperando en el escenario 1. | A ya confirmó o deshizo, o B1 se ejecutó en la ventana de A. | Ejecute **[Reinicio]** en A y B y repita A1 → B1. |
| No aparece el `Msg 1205` en el escenario 2 o 3. | Algún bloque se ejecutó fuera de orden, o A2 se canceló. | **[Reinicio]** en A y B y repita estrictamente la tabla de orden. |
| La víctima es A en lugar de B. | No se ejecutó `SET DEADLOCK_PRIORITY LOW` en B (B1). | Repita el escenario con B1 completo. |
| El procedimiento 7 no devuelve filas. | El bloqueo duró menos de 5-10 s, o la sesión XE / el umbral no estaban activos. | Compruebe los procedimientos 2 y 3 y mantenga B bloqueada al menos 15 s. |
| El procedimiento 10 no devuelve filas. | La sesión XE no estaba iniciada cuando ocurrió el deadlock. | Use la consulta alternativa de `system_health`. |
| `ALTER DATABASE ... READ_COMMITTED_SNAPSHOT` tarda o falla. | Hay transacciones abiertas o sesiones usando la base. | Ejecute **[Reinicio]** en A y B. `WITH ROLLBACK IMMEDIATE` deshace las que queden. |
| Tras activar RCSI, B1 sigue esperando. | B1 se ejecutó antes de que terminara el `ALTER`, o la sesión B tiene otro nivel de aislamiento. | Ejecute **[Reinicio]** en B y repita A1 → B1. |
| Al final los datos no coinciden con la foto inicial. | Alguna transacción terminó con `COMMIT` o quedó abierta. | Revise `@@TRANCOUNT` en A y B. Si hubo `COMMIT`, restaure manualmente los valores de la foto inicial o el respaldo de la base. |
