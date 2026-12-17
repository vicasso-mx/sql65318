# Laboratorio 3. Diagnóstico con Query Store y planes forzados (AdventureWorks2022)

**Objetivo:** Usar Query Store sobre la base `AdventureWorks2022` para detectar una regresión de rendimiento real causada por *parameter sniffing*, identificar el plan óptimo, forzarlo, evaluar una alternativa con Query Store hints y dejar Query Store configurado y documentado como en producción.

**Tiempo estimado:** 50 minutos.

**Plataforma:** Portal de Azure con una VM de Windows Server que ejecuta SQL Server 2025 y SSMS 22.

## Escenario

El área comercial usa un informe de **historial de ventas por producto**. Desde la aplicación se invoca un procedimiento almacenado que recibe un `ProductID` y devuelve cada línea de pedido de ese producto con la fecha, el cliente y el territorio del pedido.

Tras el mantenimiento nocturno, el equipo reporta que el informe "a veces vuela y a veces se arrastra". No se cambió ninguna línea de código. Usted es el DBA y debe demostrar con evidencia qué ocurrió y estabilizar el rendimiento.

La causa es la distribución desigual de los datos de `Sales.SalesOrderDetail`:

| ProductID | Producto | Líneas de pedido |
| --- | --- | --- |
| 870 | Water Bottle - 30 oz. | ~4 688 |
| 897 | LL Touring Frame - Blue, 58 | 2 |

SQL Server compila el plan del procedimiento con el **primer valor** que recibe y lo reutiliza para todos los demás. Si el primero es 897, el plan óptimo para 2 filas (Index Seek + Key Lookup) se aplica a las 4 688 filas de 870, y las lecturas lógicas se multiplican aproximadamente por 19.

> **Nota:** El laboratorio no crea bases de datos adicionales. Todo el trabajo ocurre en `AdventureWorks2022`, con objetos propios aislados en el esquema `Lab`. El procedimiento 16 elimina esos objetos. Si dispone de un respaldo, también puede restaurar la base al terminar.

## Requisitos previos

- Acceso al portal de Azure con la VM `65318-SQL-SRV` en ejecución y accesible por RDP.
- SQL Server Management Studio 22 instalado en la VM.
- SQL Server 2025 Developer o Enterprise Edition (Query Store hints requiere SQL Server 2022 o posterior).
- Base de datos `AdventureWorks2022` restaurada, con sus tablas, índices y datos originales.
- Permisos `sysadmin` o `db_owner` en `AdventureWorks2022`.

## Cómo leer las fichas de cada script

Antes de cada bloque de código encontrará una ficha como esta:

> **Qué hace:** resumen de la acción.
> **Qué leer en el resultado:** significado de las columnas relevantes.
> **Por qué:** motivo para ejecutarlo y, cuando aplica, por qué se usa `JOIN` o `CROSS APPLY`.

## Procedimientos

### 1. Conectarse a la VM de Azure y abrir SQL Server Management Studio 22

1. Abra el [portal de Azure](https://portal.azure.com).
2. Vaya a **Virtual Machines**.
3. Localice y seleccione `65318-SQL-SRV`.
4. Haga clic en **Connect > RDP** y descargue el archivo RDP.
5. Conéctese con las credenciales proporcionadas.
6. Después de iniciar sesión, abra **SQL Server Management Studio 22** desde Inicio.
7. En **Connect to Server**, indique:
   - **Server type:** `Database Engine`.
   - **Server name:** `localhost` o `(local)`.
   - **Authentication:** `Windows Authentication`.
8. Haga clic en **Connect**.

**Resultado esperado:** SSMS 22 se conecta y Object Explorer muestra la instancia local con sus bases de datos.

**Verificación:** Expanda **Databases** y confirme que aparece `AdventureWorks2022`.

### 2. Diagnosticar el estado inicial de la base de datos

> **Qué hace:** Consulta, sin modificar nada, el nivel de compatibilidad, el estado de Query Store y tres opciones de configuración de la base.
>
> **Qué leer en el resultado:**
> - `compatibility_level`: con 160 o superior está disponible *Parameter Sensitive Plan optimization* (PSP).
> - `actual_state_desc`: estado real de Query Store (`OFF`, `READ_WRITE`, `READ_ONLY`). Si difiere de `desired_state_desc`, Query Store pasó a solo lectura por algún problema, y `readonly_reason` indica el motivo.
> - `query_capture_mode_desc`: qué consultas se capturan (`ALL`, `AUTO`, `CUSTOM`, `NONE`).
> - `interval_length_minutes`: tamaño de cada intervalo de agregación de estadísticas.
> - `current_storage_size_mb` / `max_storage_size_mb`: espacio usado frente al máximo permitido.
> - `PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = 1`: el optimizador puede crear variantes de plan según el valor del parámetro.
> - `OPTIMIZED_PLAN_FORCING = 1`: SQL Server reutiliza parte de la compilación de un plan forzado para reducir su costo.
>
> **Por qué:** Antes de cambiar la configuración de una base hay que registrar su punto de partida. Anote estos valores: los necesitará en el procedimiento 16 si desea restaurarlos.

```sql
USE AdventureWorks2022;
GO
-- Nivel de compatibilidad y si Query Store está activo
SELECT d.name, d.compatibility_level, d.is_query_store_on
FROM sys.databases AS d
WHERE d.database_id = DB_ID();

-- Configuración actual de Query Store
SELECT actual_state_desc, desired_state_desc, readonly_reason,
       query_capture_mode_desc, interval_length_minutes, flush_interval_seconds,
       max_storage_size_mb, current_storage_size_mb, stale_query_threshold_days,
       size_based_cleanup_mode_desc, wait_stats_capture_mode_desc
FROM sys.database_query_store_options;

-- Opciones del optimizador relevantes para el laboratorio
SELECT name, value
FROM sys.database_scoped_configurations
WHERE name IN (N'PARAMETER_SENSITIVE_PLAN_OPTIMIZATION',
               N'PARAMETER_SNIFFING',
               N'OPTIMIZED_PLAN_FORCING');
GO
```

**Resultado esperado:** Tres conjuntos de resultados. Es habitual ver `compatibility_level` 160 o 170, Query Store en `READ_WRITE` (habilitado por defecto en bases nuevas desde SQL Server 2022) y `PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = 1`.

**Verificación:** Anote `query_capture_mode_desc`, `interval_length_minutes`, `max_storage_size_mb` y el valor de `PARAMETER_SENSITIVE_PLAN_OPTIMIZATION`.

### 3. Preparar AdventureWorks2022 para el laboratorio

> **Qué hace:**
> 1. Crea el esquema `Lab`, que contendrá todos los objetos del laboratorio.
> 2. Habilita Query Store y aplica una configuración pensada para el laboratorio.
> 3. Vacía Query Store para empezar con datos limpios.
> 4. Desactiva PSP en la base.
> 5. Vacía la caché de planes de la base.
>
> **Qué leer en el resultado:** `actual_state_desc = READ_WRITE`, `query_capture_mode_desc = ALL`, `interval_length_minutes = 1`, `PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = 0` y una fila con el esquema `Lab`.
>
> **Por qué cada opción:**
> - **Esquema `Lab`:** aísla los objetos del laboratorio de las tablas de negocio y facilita la limpieza (`DROP SCHEMA` al final).
> - **`QUERY_CAPTURE_MODE = ALL`:** captura todas las consultas. En producción se usa `AUTO` o `CUSTOM` para ignorar las triviales, pero aquí queremos ver el procedimiento desde su primera ejecución.
> - **`INTERVAL_LENGTH_MINUTES = 1` y `DATA_FLUSH_INTERVAL_SECONDS = 60`:** intervalos cortos para que los informes de SSMS distingan el "antes" y el "después" en pocos minutos. En producción, 60 minutos y 900 segundos son valores razonables (procedimiento 14).
> - **`WAIT_STATS_CAPTURE_MODE = ON`:** guarda también las esperas por plan (procedimiento 13).
> - **`SET QUERY_STORE CLEAR`:** borra el historial capturado para que los informes muestren solo este escenario. **No lo haga en producción** sin respaldar antes la información.
> - **`PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = OFF`:** con PSP activo, SQL Server 2022/2025 podría generar planes distintos para valores "grandes" y "pequeños" del parámetro y ocultar la regresión que queremos estudiar. Se desactiva para reproducir el problema clásico y se reactiva al final.
> - **`CLEAR PROCEDURE_CACHE`:** elimina los planes en caché solo de esta base (a diferencia de `DBCC FREEPROCCACHE`, que afecta a toda la instancia).

```sql
USE AdventureWorks2022;
GO
-- 1. Esquema propio del laboratorio
IF SCHEMA_ID(N'Lab') IS NULL
    EXEC (N'CREATE SCHEMA Lab AUTHORIZATION dbo;');
GO
-- 2. Habilitar Query Store con configuración de laboratorio
ALTER DATABASE CURRENT SET QUERY_STORE = ON;
GO
ALTER DATABASE CURRENT SET QUERY_STORE
(
    OPERATION_MODE              = READ_WRITE,
    QUERY_CAPTURE_MODE          = ALL,
    INTERVAL_LENGTH_MINUTES     = 1,
    DATA_FLUSH_INTERVAL_SECONDS = 60,
    MAX_STORAGE_SIZE_MB         = 1024,
    CLEANUP_POLICY              = (STALE_QUERY_THRESHOLD_DAYS = 30),
    SIZE_BASED_CLEANUP_MODE     = AUTO,
    MAX_PLANS_PER_QUERY         = 200,
    WAIT_STATS_CAPTURE_MODE     = ON
);
GO
-- 3. Empezar con Query Store vacío
ALTER DATABASE CURRENT SET QUERY_STORE CLEAR;
GO
-- 4. Desactivar PSP para reproducir el parameter sniffing clásico
ALTER DATABASE SCOPED CONFIGURATION SET PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = OFF;
GO
-- 5. Vaciar la caché de planes de esta base de datos
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
-- Verificación
SELECT actual_state_desc, query_capture_mode_desc, interval_length_minutes,
       flush_interval_seconds, current_storage_size_mb
FROM sys.database_query_store_options;

SELECT name, value
FROM sys.database_scoped_configurations
WHERE name = N'PARAMETER_SENSITIVE_PLAN_OPTIMIZATION';

SELECT name AS schema_name
FROM sys.schemas
WHERE name = N'Lab';
GO
```

**Resultado esperado:**

```text
actual_state_desc  query_capture_mode_desc  interval_length_minutes  flush_interval_seconds  current_storage_size_mb
READ_WRITE         ALL                      1                        60                      0

name                                    value
PARAMETER_SENSITIVE_PLAN_OPTIMIZATION   0

schema_name
Lab
```

**Verificación:** Confirme los tres valores y que el esquema `Lab` aparece en **AdventureWorks2022 > Security > Schemas**.

### 4. Perfilar la distribución de los datos

> **Qué hace:** Muestra los 5 productos con más líneas de pedido y los 5 con menos. Después lee el histograma de estadísticas que usa el optimizador para estimar cuántas filas devolverá cada `ProductID`.
>
> **Qué leer en el resultado:**
> - `Segmento`: alto o bajo volumen.
> - `OrderLines`: número de líneas en `Sales.SalesOrderDetail`, que es lo que leerá el informe.
> - `UnitsSold`: unidades vendidas (`SUM(OrderQty)`), como contexto de negocio.
> - `PctOfLines`: porcentaje del total de líneas que representa el producto.
> - `estimated_rows_equal` (histograma): filas que el optimizador **cree** que hay para ese valor exacto. Es el número que usará al compilar el plan.
>
> **Por qué:** El *parameter sniffing* solo es un problema cuando los datos están sesgados. Comprobarlo antes de tocar nada evita "arreglar" algo que no está roto.
>
> **Por qué el `JOIN` con `Production.Product`:** `SalesOrderDetail` solo guarda el `ProductID`. El `INNER JOIN` por la clave primaria de `Product` añade el nombre comercial, de modo que el resultado se puede comentar con el área de negocio.
>
> **Por qué `CROSS APPLY` con `sys.dm_db_stats_histogram`:** esa DMF necesita como argumentos el `object_id` y el `stats_id` de cada estadística. `CROSS APPLY` la invoca una vez por cada fila de `sys.stats` y devuelve las filas del histograma; un `JOIN` no puede pasar columnas como argumentos de una función.

```sql
USE AdventureWorks2022;
GO
-- Productos con más y con menos líneas de pedido
WITH Distribucion AS
(
    SELECT d.ProductID,
           COUNT_BIG(*)    AS OrderLines,
           SUM(d.OrderQty) AS UnitsSold
    FROM Sales.SalesOrderDetail AS d
    GROUP BY d.ProductID
),
Ranking AS
(
    SELECT x.*,
           ROW_NUMBER() OVER (ORDER BY x.OrderLines DESC) AS RankMax,
           ROW_NUMBER() OVER (ORDER BY x.OrderLines ASC)  AS RankMin,
           CAST(100.0 * x.OrderLines / SUM(x.OrderLines) OVER () AS decimal(5,2)) AS PctOfLines
    FROM Distribucion AS x
)
SELECT CASE WHEN r.RankMax <= 5 THEN N'Alto volumen' ELSE N'Bajo volumen' END AS Segmento,
       r.ProductID,
       p.Name AS ProductName,
       r.OrderLines,
       r.UnitsSold,
       r.PctOfLines
FROM Ranking AS r
INNER JOIN Production.Product AS p
    ON p.ProductID = r.ProductID
WHERE r.RankMax <= 5 OR r.RankMin <= 5
ORDER BY r.OrderLines DESC;
GO
-- Lo que "ve" el optimizador: histograma del índice por ProductID
SELECT s.name           AS stats_name,
       h.range_high_key AS ProductID,
       h.equal_rows     AS estimated_rows_equal,
       h.range_rows,
       h.distinct_range_rows
FROM sys.stats AS s
CROSS APPLY sys.dm_db_stats_histogram(s.object_id, s.stats_id) AS h
WHERE s.object_id = OBJECT_ID(N'Sales.SalesOrderDetail')
  AND s.name = N'IX_SalesOrderDetail_ProductID'
  AND CAST(h.range_high_key AS int) IN (870, 712, 897);
GO
```

**Resultado esperado:**

```text
Segmento      ProductID  ProductName                       OrderLines  PctOfLines
Alto volumen  870        Water Bottle - 30 oz.             4688        3.86
Alto volumen  712        AWC Logo Cap                      3382        2.79
...
Bajo volumen  897        LL Touring Frame - Blue, 58       2           0.00
(10 rows affected)
```

En el histograma, `estimated_rows_equal` debería coincidir o aproximarse a 4 688 (870), 3 382 (712) y 2 (897). Si alguno de esos valores no es límite de un paso del histograma, no aparecerá su fila; no afecta al laboratorio.

**Verificación:** Confirme que entre el producto de mayor volumen y el de menor hay una diferencia de más de tres órdenes de magnitud.

### 5. Crear el procedimiento del informe

> **Qué hace:** Crea `Lab.usp_ProductSalesHistory`, que simula el procedimiento que llama la aplicación comercial. Devuelve las líneas de pedido de un producto, ordenadas de la más reciente a la más antigua.
>
> **Qué leer en el resultado:** una fila de `sys.objects` con `type_desc = SQL_STORED_PROCEDURE`.
>
> **Por qué un procedimiento almacenado:** las aplicaciones reales usan procedimientos o consultas parametrizadas. Su plan se compila una vez y se **reutiliza** desde la caché, que es justo el mecanismo que produce el *parameter sniffing*. Una consulta con literales generaría un plan por cada valor y no reproduciría el problema.
>
> **Por qué el `INNER JOIN` entre `SalesOrderDetail` y `SalesOrderHeader`:**
> - El detalle aporta lo que se vendió (`OrderQty`, `UnitPrice`, `LineTotal`).
> - La cabecera aporta el contexto del pedido (`OrderDate`, `CustomerID`, `TerritoryID`).
> - Se une por `SalesOrderID`, la clave del índice clustered de ambas tablas.
> - El optimizador elegirá cómo unirlas (Nested Loops, Merge o Hash) según cuántas filas estime para el `ProductID`. Esa elección es la que cambia entre un plan y otro.
>
> **Qué lee cada columna devuelta:**
> - `SalesOrderID`: número interno del pedido.
> - `OrderDate`: fecha del pedido (también es el criterio de orden).
> - `CustomerID`: cliente que compró.
> - `TerritoryID`: territorio de venta.
> - `OrderQty`: unidades de la línea.
> - `UnitPrice`: precio unitario.
> - `LineTotal`: importe de la línea (columna calculada con el descuento aplicado).

```sql
USE AdventureWorks2022;
GO
CREATE OR ALTER PROCEDURE Lab.usp_ProductSalesHistory
    @ProductID int
AS
BEGIN
    SET NOCOUNT ON;

    SELECT h.SalesOrderID,
           h.OrderDate,
           h.CustomerID,
           h.TerritoryID,
           d.OrderQty,
           d.UnitPrice,
           d.LineTotal
    FROM Sales.SalesOrderDetail AS d
    INNER JOIN Sales.SalesOrderHeader AS h
        ON h.SalesOrderID = d.SalesOrderID
    WHERE d.ProductID = @ProductID
    ORDER BY h.OrderDate DESC;
END;
GO
SELECT SCHEMA_NAME(o.schema_id) AS schema_name, o.name, o.type_desc, o.create_date
FROM sys.objects AS o
WHERE o.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory');
GO
```

**Resultado esperado:**

```text
schema_name  name                      type_desc              create_date
Lab          usp_ProductSalesHistory   SQL_STORED_PROCEDURE   2026-...
```

**Verificación:** En Object Explorer, expanda **AdventureWorks2022 > Programmability > Stored Procedures** y confirme que aparece `Lab.usp_ProductSalesHistory`.

### 6. Establecer el baseline: plan compilado con un producto de alto volumen

Antes de ejecutar la carga, evite que SSMS dibuje miles de filas en la cuadrícula:

1. Vaya a **Query > Query Options... > Results > Grid**.
2. Marque **Discard results after execution** y haga clic en **OK**.

La opción solo afecta a esta ventana de consulta. Los mensajes de **Messages** se siguen mostrando.

> **Qué hace:**
> 1. Marca el procedimiento para recompilar.
> 2. Lo ejecuta primero con el producto 870, de modo que el plan se compila con 4 688 filas estimadas.
> 3. Mide sus lecturas lógicas.
> 4. Simula un día normal de uso: 20 consultas al producto 870, 10 al 712 y 10 al 897.
>
> **Qué leer en el resultado (pestaña Messages):** en `Table 'SalesOrderDetail'. Scan count 1, logical reads N` y `Table 'SalesOrderHeader'... logical reads N`, el valor de `logical reads` es el número de páginas de 8 KB leídas desde memoria. Es la métrica más estable para comparar planes, porque no depende de la carga de la VM.
>
> **Por qué `sp_recompile`:** garantiza que la **siguiente** ejecución compile un plan nuevo con el valor que le pasemos. Así controlamos qué plan queda en caché.
>
> **Por qué `GO n`:** `GO 20` repite el lote 20 veces. Query Store necesita varias ejecuciones para calcular promedios fiables por plan e intervalo.

```sql
USE AdventureWorks2022;
GO
-- El siguiente EXEC compilará un plan nuevo
EXEC sp_recompile N'Lab.usp_ProductSalesHistory';
GO
-- Primera ejecución: compila con ProductID 870 (alto volumen)
SET STATISTICS IO ON;
EXEC Lab.usp_ProductSalesHistory @ProductID = 870;
SET STATISTICS IO OFF;
GO
-- Carga de trabajo "normal" que reutiliza el plan en caché
EXEC Lab.usp_ProductSalesHistory @ProductID = 870;
GO 20
EXEC Lab.usp_ProductSalesHistory @ProductID = 712;
GO 10
EXEC Lab.usp_ProductSalesHistory @ProductID = 897;
GO 10
```

**Resultado esperado (primera ejecución):**

```text
Table 'SalesOrderDetail'. Scan count 1, logical reads ~1241, ...
Table 'SalesOrderHeader'. Scan count 1, logical reads ~686, ...
```

Alrededor de **1 900 lecturas lógicas** en total. El plan recorre una vez cada tabla (Clustered Index Scan) y las une con Merge o Hash Join. El resto de los lotes termina con `Batch execution completed 20 times` o `10 times`.

**Verificación:** Active **Include Actual Execution Plan** (`Ctrl+M`), ejecute una vez `EXEC Lab.usp_ProductSalesHistory @ProductID = 870;` y confirme que el plan muestra **Clustered Index Scan** sobre `SalesOrderDetail` y no `Key Lookup`.

### 7. Simular el incidente: el plan se recompila con un producto de bajo volumen

> **Qué hace:** Reproduce lo que pasa tras el mantenimiento nocturno.
> 1. El plan se invalida (`sp_recompile`). En la vida real ocurre tras `UPDATE STATISTICS`, un `REBUILD` de índices, un reinicio, presión de memoria o un cambio de esquema.
> 2. El **primer** usuario de la mañana consulta el producto 897 (2 filas) y el optimizador compila un plan de Index Seek + Key Lookup + Nested Loops.
> 3. El resto del día, las consultas del producto 870 reutilizan ese plan.
>
> **Qué leer en el resultado:** compare las `logical reads` de la ejecución medida con las del procedimiento 6.
>
> **Por qué:** es una regresión **determinista** y reproducible, sin cambios de código ni de datos. Es el tipo de problema para el que se diseñó Query Store: el mismo texto de consulta con dos planes y rendimientos muy distintos.

```sql
USE AdventureWorks2022;
GO
-- "Mantenimiento nocturno": el plan en caché se invalida
EXEC sp_recompile N'Lab.usp_ProductSalesHistory';
GO
-- Primer usuario del día: producto de bajo volumen
EXEC Lab.usp_ProductSalesHistory @ProductID = 897;
GO
-- El producto más vendido reutiliza ahora el plan "pequeño"
SET STATISTICS IO ON;
EXEC Lab.usp_ProductSalesHistory @ProductID = 870;
SET STATISTICS IO OFF;
GO
-- Resto de la carga del día
EXEC Lab.usp_ProductSalesHistory @ProductID = 870;
GO 20
EXEC Lab.usp_ProductSalesHistory @ProductID = 712;
GO 10
```

**Resultado esperado (ejecución medida con 870):**

```text
Table 'SalesOrderHeader'. Scan count 0, logical reads ~17751, ...
Table 'SalesOrderDetail'. Scan count 1, logical reads ~19035, ...
```

Alrededor de **36 800 lecturas lógicas**, unas 19 veces más que en el baseline, para devolver exactamente las mismas filas.

**Verificación:** Con `Ctrl+M` activo, ejecute una vez `EXEC Lab.usp_ProductSalesHistory @ProductID = 870;`. El plan debe mostrar **Index Seek** sobre `IX_SalesOrderDetail_ProductID`, **Key Lookup** sobre el índice clustered y **Nested Loops**. Pase el cursor sobre el Index Seek: **Estimated Number of Rows** ≈ 2 frente a **Actual Number of Rows** = 4 688.

### 8. Detectar la regresión con las vistas de Query Store

> **Qué hace:** Localiza en Query Store la consulta del procedimiento y muestra **una fila por plan**, con sus estadísticas de ejecución agregadas y una descripción de la forma del plan.
>
> **Qué leer en el resultado:**
> - `query_id`: identificador de la consulta en Query Store. Es el mismo para ambos planes porque el texto es idéntico.
> - `plan_id`: identificador de cada plan distinto que se compiló para esa consulta.
> - `is_forced_plan`: 1 si el plan está forzado.
> - `executions`: total de ejecuciones del plan, sumando todos los intervalos.
> - `avg_logical_reads`: lecturas promedio por ejecución, ponderadas por el número de ejecuciones de cada intervalo.
> - `max_logical_reads`: peor caso observado con ese plan. Es la métrica que mejor refleja el impacto en el producto de alto volumen.
> - `avg_duration_ms` / `avg_cpu_ms`: duración y CPU promedio en milisegundos (Query Store las guarda en microsegundos).
> - `plan_shape`: clasificación de la forma del plan según los operadores que contiene.
> - `first_execution` / `last_execution`: cuándo se usó el plan por primera y última vez.
>
> **Por qué:** los informes gráficos son cómodos, pero las vistas permiten automatizar, documentar y obtener los identificadores exactos que usaremos para forzar el plan.
>
> **Por qué `JOIN` entre `query_store_query` y `query_store_plan`:** relación 1:N; cada consulta puede tener varios planes.
>
> **Por qué `CROSS APPLY` para las estadísticas:** `sys.query_store_runtime_stats` guarda **una fila por plan, intervalo y tipo de ejecución**. Un `JOIN` directo repetiría cada plan una vez por intervalo y obligaría a interpretar promedios parciales. El `CROSS APPLY` ejecuta una subconsulta agregada **por cada plan** y devuelve una sola fila con totales y promedios ponderados (`SUM(avg × count) / SUM(count)`). Un promedio de promedios sería incorrecto.
>
> **Por qué `CROSS APPLY (VALUES ...)` para `plan_shape`:** crea una columna calculada con nombre propio que se puede reutilizar en `SELECT`, `WHERE` u `ORDER BY` sin repetir el `CASE`.

```sql
USE AdventureWorks2022;
GO
SELECT q.query_id,
       p.plan_id,
       p.is_forced_plan,
       s.executions,
       s.avg_logical_reads,
       s.max_logical_reads,
       s.avg_duration_ms,
       s.avg_cpu_ms,
       f.plan_shape,
       s.first_execution,
       s.last_execution
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
CROSS APPLY
(
    -- Estadísticas agregadas de TODOS los intervalos de este plan
    SELECT SUM(rs.count_executions) AS executions,
           CAST(SUM(rs.avg_logical_io_reads * rs.count_executions)
                / NULLIF(SUM(rs.count_executions), 0) AS decimal(18,0))          AS avg_logical_reads,
           CAST(MAX(rs.max_logical_io_reads) AS decimal(18,0))                    AS max_logical_reads,
           CAST(SUM(rs.avg_duration * rs.count_executions)
                / NULLIF(SUM(rs.count_executions), 0) / 1000.0 AS decimal(18,2)) AS avg_duration_ms,
           CAST(SUM(rs.avg_cpu_time * rs.count_executions)
                / NULLIF(SUM(rs.count_executions), 0) / 1000.0 AS decimal(18,2)) AS avg_cpu_ms,
           MIN(rs.first_execution_time) AS first_execution,
           MAX(rs.last_execution_time)  AS last_execution
    FROM sys.query_store_runtime_stats AS rs
    WHERE rs.plan_id = p.plan_id
) AS s
CROSS APPLY
(
    -- Forma del plan a partir de su XML
    VALUES (CASE
                WHEN p.query_plan LIKE N'%Lookup="1"%'
                    THEN N'Index Seek + Key Lookup (Nested Loops)'
                WHEN p.query_plan LIKE N'%PhysicalOp="Clustered Index Scan"%'
                    THEN N'Clustered Index Scan + Join'
                ELSE N'Otro'
            END)
) AS f(plan_shape)
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
ORDER BY q.query_id, s.avg_logical_reads;
GO
```

**Resultado esperado:** dos filas con el mismo `query_id` y distinto `plan_id`.

```text
query_id plan_id is_forced_plan executions avg_logical_reads max_logical_reads plan_shape
1        1       0              41         ~1800             ~1930             Clustered Index Scan + Join
1        2       0              32         ~30000            ~36800            Index Seek + Key Lookup (Nested Loops)
```

Los identificadores y los promedios exactos pueden variar. Lo importante es que el plan Key Lookup tiene un `max_logical_reads` del orden de 19 veces el del plan Scan.

**Verificación:** Anote el `query_id` y el `plan_id` del plan **Clustered Index Scan + Join**. Es el candidato a forzar.

> **Atención al interpretar promedios:** cada plan se ejecutó con una mezcla distinta de productos, así que sus promedios no son del todo comparables. Por eso conviene mirar también `max_logical_reads` (peor caso) y comprobar el plan con el mismo parámetro, como hicimos en los procedimientos 6 y 7.

### 9. Confirmar la regresión con los informes de Query Store en SSMS 22

1. En Object Explorer, haga clic derecho en `AdventureWorks2022` y elija **Refresh**. Expanda **Query Store**.
2. Abra **Top Resource Consuming Queries** y configúrelo con **Configure** (esquina superior derecha):
   - **Resource Consumption Criteria:** `Logical Reads`, estadística `Avg`.
   - **Time Interval:** `Last hour`.
   - **Return:** `Top 25`.
3. Seleccione la barra de la consulta del procedimiento. En el panel **Plan summary** verá dos puntos de colores, uno por `plan_id`, a alturas muy distintas.
4. Abra **Queries With High Variation** con la métrica `Logical Reads` y la estadística `Std Dev`. El procedimiento debe aparecer entre las primeras consultas. La alta variación es la firma típica del *parameter sniffing*.
5. Abra **Regressed Queries** y en **Configure** indique:
   - **Based on:** `Logical Reads`, estadística `Avg`.
   - **Recent:** `Custom`, desde la hora en que ejecutó el procedimiento 7 hasta ahora.
   - **History:** `Last hour`.
6. Haga clic derecho sobre cada punto del **Plan summary** y elija **View Plan** (o selecciónelo) para ver el plan gráfico en el panel inferior.

> **Por qué configurar Recent e History:** por defecto, Regressed Queries compara la **última hora** con la **última semana**. En un laboratorio de 50 minutos ambas fases caen en "la última hora" y el informe puede quedar vacío. Ajustar las ventanas a los tiempos reales del ejercicio es lo que permite ver la regresión.

**Resultado esperado:** El procedimiento aparece en los tres informes con dos planes. El plan Key Lookup tiene un promedio de lecturas lógicas muy superior.

**Verificación:** Confirme en **Plan summary** que el plan con menos lecturas es el mismo `plan_id` que anotó en el procedimiento 8.

### 10. Forzar el plan óptimo desde Query Store

Puede hacerlo por interfaz o por T-SQL.

**Opción A: interfaz.** En **Top Resource Consuming Queries** o **Regressed Queries**, seleccione el punto del plan Clustered Index Scan, haga clic en **Force Plan** y confirme con **Yes**. Aparecerá una marca junto al plan.

**Opción B: T-SQL (recomendada para documentar y automatizar).**

> **Qué hace:** Obtiene automáticamente el `query_id` y el `plan_id` del plan con el **menor peor caso de lecturas** (`max_logical_reads`) y lo fuerza con `sp_query_store_force_plan`. Después muestra el estado de forzado de todos los planes de la consulta.
>
> **Qué leer en el resultado:**
> - En **Messages**: `Forzando plan_id = X para query_id = Y`.
> - `is_forced_plan`: 1 en el plan elegido.
> - `plan_forcing_type_desc`: `MANUAL` (forzado por un usuario) o `AUTO` (forzado por Automatic Tuning).
>
> **Por qué forzar y no cambiar el código:** el forzado se aplica de inmediato, no requiere desplegar la aplicación y es reversible con un solo comando. El plan Scan tiene un costo **acotado** para cualquier producto (unas 1 400 a 1 900 lecturas). El plan Key Lookup es excelente para productos pequeños (unas 25 lecturas), pero se dispara a unas 36 800 en los grandes. Para un informe en producción, un rendimiento predecible es más valioso que el óptimo ocasional.
>
> **Por qué obtener los identificadores por código:** evita copiar valores a mano. El mismo script funciona en cualquier servidor aunque los identificadores cambien.
>
> **Por qué `CROSS APPLY`:** igual que en el procedimiento 8, agrega todos los intervalos de cada plan en un único valor comparable antes de ordenar.

```sql
USE AdventureWorks2022;
GO
DECLARE @query_id bigint, @plan_id bigint;

SELECT TOP (1)
       @query_id = q.query_id,
       @plan_id  = p.plan_id
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
CROSS APPLY
(
    SELECT MAX(rs.max_logical_io_reads) AS max_logical_reads
    FROM sys.query_store_runtime_stats AS rs
    WHERE rs.plan_id = p.plan_id
) AS s
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
ORDER BY s.max_logical_reads ASC;

PRINT CONCAT(N'Forzando plan_id = ', @plan_id, N' para query_id = ', @query_id);

EXEC sys.sp_query_store_force_plan @query_id = @query_id, @plan_id = @plan_id;
GO
-- Estado de forzado de los planes del procedimiento
SELECT p.query_id, p.plan_id, p.is_forced_plan, p.plan_forcing_type_desc
FROM sys.query_store_plan AS p
INNER JOIN sys.query_store_query AS q
    ON q.query_id = p.query_id
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
ORDER BY p.plan_id;
GO
```

**Resultado esperado:**

```text
Forzando plan_id = 1 para query_id = 1

query_id  plan_id  is_forced_plan  plan_forcing_type_desc
1         1        1               MANUAL
1         2        0               NONE
```

**Verificación:** Solo el plan Clustered Index Scan + Join tiene `is_forced_plan = 1`.

### 11. Comprobar que el plan forzado resiste el escenario del incidente

> **Qué hace:** Repite exactamente el incidente del procedimiento 7: invalida el plan y la primera llamada usa el producto 897. Después ejecuta 870 y comprueba que, pese a todo, SQL Server usa el plan forzado. Por último consulta el estado del forzado y el plan que hay en caché.
>
> **Qué leer en el resultado:**
> - `logical reads` de 870 de nuevo en torno a 1 900. Para 897 verá unas 1 400; es el costo asumido del forzado.
> - `force_failure_count` / `last_force_failure_reason_desc`: número de veces que SQL Server **no** pudo aplicar el plan forzado y el motivo (por ejemplo, un índice eliminado). Deben ser 0 y `NONE`.
> - `count_compiles`: compilaciones del plan; aumenta porque `sp_recompile` obliga a recompilar y Query Store vuelve a aplicar el plan.
> - `plan_forzado_por_query_store`: `Sí` si el XML del plan en caché contiene el atributo `UsePlan="true"`, que es la marca que deja el forzado.
>
> **Por qué:** forzar un plan no sirve de nada si no sobrevive al evento que causó el problema. Esta prueba lo demuestra.
>
> **Por qué `CROSS APPLY` con `sys.dm_exec_query_plan`:** esa función recibe un `plan_handle` y devuelve el XML del plan en caché. `CROSS APPLY` la invoca por cada fila de `sys.dm_exec_procedure_stats`. El segundo `CROSS APPLY` obtiene, para el mismo `plan_handle`, las lecturas de la última ejecución desde `sys.dm_exec_query_stats`.

```sql
USE AdventureWorks2022;
GO
-- Repetir el incidente
EXEC sp_recompile N'Lab.usp_ProductSalesHistory';
GO
SET STATISTICS IO ON;
EXEC Lab.usp_ProductSalesHistory @ProductID = 897;  -- primera llamada: producto pequeño
EXEC Lab.usp_ProductSalesHistory @ProductID = 870;  -- producto grande
SET STATISTICS IO OFF;
GO
EXEC Lab.usp_ProductSalesHistory @ProductID = 870;
GO 10
-- Estado del forzado en Query Store
SELECT p.plan_id,
       p.is_forced_plan,
       p.plan_forcing_type_desc,
       p.force_failure_count,
       p.last_force_failure_reason_desc,
       p.count_compiles,
       p.last_compile_start_time,
       p.last_execution_time
FROM sys.query_store_plan AS p
INNER JOIN sys.query_store_query AS q
    ON q.query_id = p.query_id
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
ORDER BY p.plan_id;
GO
-- Plan que está realmente en caché
SELECT ps.execution_count,
       qs.last_logical_reads,
       CASE WHEN CAST(qp.query_plan AS nvarchar(max)) LIKE N'%UsePlan="true"%'
            THEN N'Sí' ELSE N'No' END AS plan_forzado_por_query_store
FROM sys.dm_exec_procedure_stats AS ps
CROSS APPLY sys.dm_exec_query_plan(ps.plan_handle) AS qp
CROSS APPLY
(
    SELECT TOP (1) s.last_logical_reads
    FROM sys.dm_exec_query_stats AS s
    WHERE s.plan_handle = ps.plan_handle
) AS qs
WHERE ps.database_id = DB_ID()
  AND ps.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory');
GO
```

**Resultado esperado:**

```text
Table 'SalesOrderDetail'. Scan count 1, logical reads ~1241   <- 897
Table 'SalesOrderHeader'. Scan count 1, logical reads ~187
Table 'SalesOrderDetail'. Scan count 1, logical reads ~1241   <- 870
Table 'SalesOrderHeader'. Scan count 1, logical reads ~686

plan_id is_forced_plan plan_forcing_type_desc force_failure_count last_force_failure_reason_desc
1       1              MANUAL                 0                   NONE
2       0              NONE                   0                   NONE

execution_count last_logical_reads plan_forzado_por_query_store
12              ~1927              Sí
```

**Verificación:** Con `Ctrl+M`, ejecute `EXEC Lab.usp_ProductSalesHistory @ProductID = 870;`. En el plan real, haga clic en el operador `SELECT` y abra **Properties** (`F4`). Confirme que **Use plan** vale `True` y que no aparece ningún Key Lookup.

### 12. Evaluar una alternativa: Query Store hints

Forzar un plan no es la única opción. Desde SQL Server 2022, Query Store permite **añadir hints a una consulta sin modificar su código** con `sp_query_store_set_hints`. Aquí se evalúa `OPTION (RECOMPILE)`, que compila un plan a medida en cada ejecución.

> **Qué hace:**
> 1. Quita el forzado del plan.
> 2. Aplica el hint `RECOMPILE` a la consulta.
> 3. Ejecuta 897 y 870 para medir lecturas y costo de compilación.
> 4. Retira el hint y vuelve a forzar el plan Scan.
>
> **Qué leer en el resultado:**
> - `query_hint_text`: hint aplicado.
> - `source_desc`: origen del hint (`User`).
> - `query_hint_failure_count` / `last_query_hint_failure_reason_desc`: deben ser 0 y `NONE`. Un valor distinto indica que el hint no se pudo aplicar.
> - `logical reads`: con `RECOMPILE`, 897 vuelve a unas 25 lecturas y 870 a unas 1 900. Es lo mejor de ambos planes.
> - `count_compiles` y `avg_compile_ms`: el precio de esa ventaja. **Cada** ejecución compila y consume CPU.
>
> **Por qué:** decidir con evidencia. `RECOMPILE` da el mejor plan para cada valor, pero en un informe que se ejecuta miles de veces al día el costo de compilación puede superar al de las lecturas ahorradas. Forzar el plan Scan no tiene costo de compilación y da un tiempo predecible. Una tercera vía es reactivar PSP (procedimiento 16).
>
> **Por qué volver a forzar el plan con `CROSS APPLY (VALUES ...)`:** con `RECOMPILE` pueden registrarse planes nuevos, incluso uno con pocas lecturas compilado para 897. Para volver a forzar el plan correcto se filtra por su forma (`plan_shape`) y se toma el más antiguo (`MIN(plan_id)`), que es el del baseline.

```sql
USE AdventureWorks2022;
GO
-- 1. Quitar el forzado y aplicar un Query Store hint
DECLARE @query_id bigint, @plan_id bigint;

SELECT @query_id = p.query_id,
       @plan_id  = p.plan_id
FROM sys.query_store_plan AS p
INNER JOIN sys.query_store_query AS q
    ON q.query_id = p.query_id
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
  AND p.is_forced_plan = 1;

EXEC sys.sp_query_store_unforce_plan @query_id = @query_id, @plan_id = @plan_id;
EXEC sys.sp_query_store_set_hints  @query_id = @query_id, @query_hints = N'OPTION (RECOMPILE)';
GO
SELECT h.query_hint_id, h.query_id, h.query_hint_text, h.source_desc,
       h.query_hint_failure_count, h.last_query_hint_failure_reason_desc
FROM sys.query_store_query_hints AS h;
GO
-- 2. Medir con el hint activo
SET STATISTICS IO ON;
EXEC Lab.usp_ProductSalesHistory @ProductID = 897;
EXEC Lab.usp_ProductSalesHistory @ProductID = 870;
SET STATISTICS IO OFF;
GO
EXEC Lab.usp_ProductSalesHistory @ProductID = 870;
GO 5
EXEC Lab.usp_ProductSalesHistory @ProductID = 897;
GO 5
-- 3. Costo de compilación de la consulta
SELECT q.query_id,
       q.count_compiles,
       CAST(q.avg_compile_duration  / 1000.0 AS decimal(10,2)) AS avg_compile_ms,
       CAST(q.last_compile_duration / 1000.0 AS decimal(10,2)) AS last_compile_ms
FROM sys.query_store_query AS q
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory');
GO
-- 4. Decisión: retirar el hint y volver a forzar el plan Scan del baseline
DECLARE @query_id bigint, @plan_id bigint;

SELECT @query_id = q.query_id,
       @plan_id  = MIN(p.plan_id)
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
CROSS APPLY
(
    VALUES (CASE WHEN p.query_plan LIKE N'%Lookup="1"%' THEN N'Lookup' ELSE N'Scan' END)
) AS f(plan_shape)
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
  AND f.plan_shape = N'Scan'
GROUP BY q.query_id;

EXEC sys.sp_query_store_clear_hints @query_id = @query_id;
EXEC sys.sp_query_store_force_plan  @query_id = @query_id, @plan_id = @plan_id;

PRINT CONCAT(N'Hint retirado. Plan forzado de nuevo: plan_id = ', @plan_id);
GO
```

**Resultado esperado:**

```text
query_hint_id query_id query_hint_text     source_desc query_hint_failure_count last_query_hint_failure_reason_desc
1             1        OPTION (RECOMPILE)  User        0                        NONE

Table 'SalesOrderDetail'. ... logical reads ~13     <- 897 con RECOMPILE
Table 'SalesOrderHeader'. ... logical reads ~12
Table 'SalesOrderDetail'. ... logical reads ~1241   <- 870 con RECOMPILE
Table 'SalesOrderHeader'. ... logical reads ~686

query_id count_compiles avg_compile_ms last_compile_ms
1        > 12           ...            ...

Hint retirado. Plan forzado de nuevo: plan_id = 1
```

**Verificación:** `SELECT * FROM sys.query_store_query_hints;` no devuelve filas y `sys.query_store_plan` muestra de nuevo un solo plan con `is_forced_plan = 1`.

### 13. Revisar la salud y el espacio de Query Store

> **Qué hace:** Cuatro consultas de monitoreo:
> 1. Estado y ocupación de Query Store.
> 2. Inventario de lo que contiene.
> 3. Esperas registradas para cada plan del procedimiento.
> 4. Las 5 consultas de la base que más lecturas acumulan.
>
> **Qué leer en el resultado:**
> - `actual_state_desc` frente a `desired_state_desc`: si difieren, Query Store cambió de estado por sí mismo (por ejemplo, a `READ_ONLY` al llenarse). `readonly_reason` explica la causa.
> - `pct_used`: porcentaje del espacio máximo usado. Por encima del 80 % conviene ampliar `MAX_STORAGE_SIZE_MB` o revisar la política de captura.
> - `queries`, `plans`, `forced_plans`, `intervals`, `hints`: volumen de información capturada.
> - `wait_category_desc` / `total_wait_ms`: en qué esperó cada plan (CPU, Buffer IO, Memory...). Un plan con muchas lecturas suele acumular más espera de CPU o de Buffer IO.
> - `executions` / `total_logical_reads` (cuarta consulta): impacto **acumulado**, que es lo que más pesa en el servidor.
>
> **Por qué:** Query Store es un componente más de la base. Si se llena o pasa a solo lectura, deja de capturar en silencio y se pierde la capacidad de diagnóstico. Estas consultas deberían formar parte del monitoreo rutinario.
>
> **Por qué `JOIN` con `sys.query_store_wait_stats`:** las esperas se guardan por `plan_id` e intervalo. El `INNER JOIN` por `plan_id` relaciona cada espera con su plan y el `GROUP BY` agrega los intervalos.
>
> **Por qué `CROSS APPLY` en la cuarta consulta:** calcula, por cada consulta, el total de ejecuciones y de lecturas sumando todos sus planes e intervalos, y devuelve una fila por consulta lista para ordenar.

```sql
USE AdventureWorks2022;
GO
-- 1. Estado y ocupación
SELECT actual_state_desc,
       desired_state_desc,
       readonly_reason,
       current_storage_size_mb,
       max_storage_size_mb,
       CAST(100.0 * current_storage_size_mb / NULLIF(max_storage_size_mb, 0) AS decimal(5,2)) AS pct_used,
       query_capture_mode_desc,
       interval_length_minutes,
       flush_interval_seconds,
       stale_query_threshold_days,
       size_based_cleanup_mode_desc
FROM sys.database_query_store_options;
GO
-- 2. Inventario de Query Store
SELECT (SELECT COUNT(*) FROM sys.query_store_query)                         AS queries,
       (SELECT COUNT(*) FROM sys.query_store_plan)                          AS plans,
       (SELECT COUNT(*) FROM sys.query_store_plan WHERE is_forced_plan = 1) AS forced_plans,
       (SELECT COUNT(*) FROM sys.query_store_runtime_stats_interval)        AS intervals,
       (SELECT COUNT(*) FROM sys.query_store_query_hints)                   AS hints;
GO
-- 3. Esperas por plan del procedimiento
SELECT p.plan_id,
       p.is_forced_plan,
       ws.wait_category_desc,
       SUM(ws.total_query_wait_time_ms) AS total_wait_ms
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
INNER JOIN sys.query_store_wait_stats AS ws
    ON ws.plan_id = p.plan_id
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
GROUP BY p.plan_id, p.is_forced_plan, ws.wait_category_desc
ORDER BY p.plan_id, total_wait_ms DESC;
GO
-- 4. Top 5 consultas de la base por lecturas acumuladas
SELECT TOP (5)
       q.query_id,
       COALESCE(OBJECT_SCHEMA_NAME(q.object_id) + N'.' + OBJECT_NAME(q.object_id), N'(ad hoc)') AS object_name,
       LEFT(qt.query_sql_text, 80) AS query_text,
       t.executions,
       t.total_logical_reads
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_query_text AS qt
    ON qt.query_text_id = q.query_text_id
CROSS APPLY
(
    SELECT SUM(rs.count_executions)                                       AS executions,
           CAST(SUM(rs.avg_logical_io_reads * rs.count_executions) AS bigint) AS total_logical_reads
    FROM sys.query_store_plan AS p
    INNER JOIN sys.query_store_runtime_stats AS rs
        ON rs.plan_id = p.plan_id
    WHERE p.query_id = q.query_id
) AS t
WHERE qt.query_sql_text NOT LIKE N'%query_store%'
ORDER BY t.total_logical_reads DESC;
GO
```

**Resultado esperado:** `actual_state_desc = desired_state_desc = READ_WRITE`, `pct_used` muy por debajo del 1 %, `forced_plans = 1` y `hints = 0`. En las esperas, el plan Key Lookup acumula más tiempo. En el top 5, `Lab.usp_ProductSalesHistory` ocupa el primer puesto.

**Verificación:** Confirme que Query Store está en `READ_WRITE` y que `readonly_reason = 0`.

### 14. Configurar Query Store para producción

> **Qué hace:** Sustituye la configuración de laboratorio por una adecuada para un servidor de producción.
>
> **Qué leer en el resultado:**
> - `query_capture_mode_desc = CUSTOM`.
> - `capture_policy_*`: umbrales de captura configurados.
> - `interval_length_minutes = 60`.
> - `max_storage_size_mb = 2048`.
>
> **Por qué cada opción:**
> - **`QUERY_CAPTURE_MODE = CUSTOM` + `QUERY_CAPTURE_POLICY`:** solo se captura una consulta si, en una ventana de 24 horas (`STALE_CAPTURE_POLICY_THRESHOLD`), se ejecuta al menos 30 veces, consume 1 000 ms de CPU de compilación o 100 ms de CPU de ejecución. Así se descarta el ruido ad hoc y se ahorra espacio sin perder las consultas relevantes.
> - **`INTERVAL_LENGTH_MINUTES = 60`:** granularidad suficiente para tendencias horarias y mucho menos espacio que intervalos de 1 minuto.
> - **`DATA_FLUSH_INTERVAL_SECONDS = 900`:** escribe a disco cada 15 minutos. Es el equilibrio habitual entre E/S y datos perdidos ante un reinicio.
> - **`MAX_STORAGE_SIZE_MB = 2048` + `SIZE_BASED_CLEANUP_MODE = AUTO`:** margen de espacio, y limpieza automática al acercarse al límite para no pasar a `READ_ONLY`.
> - **`STALE_QUERY_THRESHOLD_DAYS = 30`:** conserva un mes de historia para comparar "antes y después" de cambios.
> - **`WAIT_STATS_CAPTURE_MODE = ON`:** mantiene las esperas por plan, muy útiles para diagnosticar.
>
> Los planes forzados **no se pierden** al cambiar la configuración.

```sql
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
```

**Resultado esperado:**

```text
actual_state_desc query_capture_mode_desc capture_policy_execution_count ... stale_threshold_hours interval_length_minutes max_storage_size_mb
READ_WRITE        CUSTOM                  30                             ... 24                    60                      2048

forced_plans
1
```

**Verificación:** El plan sigue forzado (`forced_plans = 1`) después del cambio de configuración.

### 15. Documentar la decisión de forzado

> **Qué hace:**
> 1. Crea la tabla `Lab.PlanForcingLog`, una bitácora de decisiones de forzado.
> 2. Inserta un registro con métricas **calculadas a partir de Query Store**, no escritas a mano.
> 3. Consulta la bitácora junto con el estado actual del plan.
>
> **Qué leer en el resultado:**
> - `ForcedPlanMaxReads` / `RegressedPlanMaxReads`: peor caso de lecturas del plan forzado y del plan regresado.
> - `ImprovementPct`: reducción porcentual del peor caso.
> - `Reason`: justificación técnica de la decisión.
> - `ForcedBy` / `ForcedDate`: quién y cuándo, para auditoría.
> - `is_forced_plan`, `force_failure_count`: estado **actual** del forzado. Si el forzado empieza a fallar, se detecta aquí.
> - `executions_since_logged`: ejecuciones del plan forzado desde que se documentó.
>
> **Por qué:** un plan forzado es una decisión que alguien deberá revisar en el futuro, por ejemplo al cambiar índices o migrar de versión. Sin registro del motivo y de las cifras, nadie sabrá si puede retirarlo. Calcular la mejora desde Query Store evita cifras inventadas.
>
> **Por qué `CROSS APPLY` en el `INSERT`:** el primero agrega las estadísticas del plan forzado. El segundo, con `TOP (1) ... ORDER BY max_logical_reads DESC`, localiza entre los planes **no forzados** el de peor rendimiento, que es el regresado.
>
> **Por qué `JOIN` y `OUTER APPLY` en la consulta de auditoría:**
> - El `INNER JOIN` con `sys.query_store_plan` trae el estado actual del plan registrado.
> - `OUTER APPLY` cuenta las ejecuciones posteriores al registro. Se usa `OUTER` en lugar de `CROSS` para conservar la fila de la bitácora aunque todavía no haya ejecuciones nuevas.

```sql
USE AdventureWorks2022;
GO
-- 1. Tabla de bitácora
IF OBJECT_ID(N'Lab.PlanForcingLog', N'U') IS NULL
CREATE TABLE Lab.PlanForcingLog
(
    LogID                 int IDENTITY(1,1) CONSTRAINT PK_PlanForcingLog PRIMARY KEY,
    ObjectName            sysname        NOT NULL,
    QueryID               bigint         NOT NULL,
    ForcedPlanID          bigint         NOT NULL,
    RegressedPlanID       bigint         NULL,
    ForcedPlanMaxReads    decimal(18,0)  NULL,
    RegressedPlanMaxReads decimal(18,0)  NULL,
    ImprovementPct        decimal(5,2)   NULL,
    Reason                nvarchar(500)  NOT NULL,
    ForcedDate            datetime2(0)   NOT NULL CONSTRAINT DF_PlanForcingLog_ForcedDate DEFAULT (SYSDATETIME()),
    ForcedBy              sysname        NOT NULL CONSTRAINT DF_PlanForcingLog_ForcedBy   DEFAULT (SUSER_SNAME())
);
GO
-- 2. Registrar la decisión con métricas reales de Query Store
INSERT INTO Lab.PlanForcingLog
    (ObjectName, QueryID, ForcedPlanID, RegressedPlanID,
     ForcedPlanMaxReads, RegressedPlanMaxReads, ImprovementPct, Reason)
SELECT N'Lab.usp_ProductSalesHistory',
       fp.query_id,
       fp.plan_id,
       rp.plan_id,
       fs.max_reads,
       rp.max_reads,
       CAST(100.0 * (rp.max_reads - fs.max_reads) / NULLIF(rp.max_reads, 0) AS decimal(5,2)),
       N'Parameter sniffing: tras recompilar con ProductID de bajo volumen (897), el plan '
     + N'Index Seek + Key Lookup se reutilizaba para productos de alto volumen (870). '
     + N'Se fuerza el plan Clustered Index Scan + Join por su costo acotado para cualquier producto.'
FROM sys.query_store_plan AS fp
INNER JOIN sys.query_store_query AS q
    ON q.query_id = fp.query_id
CROSS APPLY
(
    SELECT CAST(MAX(rs.max_logical_io_reads) AS decimal(18,0)) AS max_reads
    FROM sys.query_store_runtime_stats AS rs
    WHERE rs.plan_id = fp.plan_id
) AS fs
CROSS APPLY
(
    SELECT TOP (1) p2.plan_id,
           CAST(MAX(rs2.max_logical_io_reads) AS decimal(18,0)) AS max_reads
    FROM sys.query_store_plan AS p2
    INNER JOIN sys.query_store_runtime_stats AS rs2
        ON rs2.plan_id = p2.plan_id
    WHERE p2.query_id = fp.query_id
      AND p2.is_forced_plan = 0
    GROUP BY p2.plan_id
    ORDER BY max_reads DESC
) AS rp
WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
  AND fp.is_forced_plan = 1;
GO
-- 3. Auditoría: bitácora + estado actual del forzado
SELECT l.LogID,
       l.ObjectName,
       l.QueryID,
       l.ForcedPlanID,
       l.RegressedPlanID,
       l.ForcedPlanMaxReads,
       l.RegressedPlanMaxReads,
       l.ImprovementPct,
       l.ForcedBy,
       l.ForcedDate,
       p.is_forced_plan,
       p.force_failure_count,
       p.last_force_failure_reason_desc,
       ISNULL(x.executions_since_logged, 0) AS executions_since_logged,
       l.Reason
FROM Lab.PlanForcingLog AS l
INNER JOIN sys.query_store_plan AS p
    ON p.plan_id = l.ForcedPlanID
OUTER APPLY
(
    SELECT SUM(rs.count_executions) AS executions_since_logged
    FROM sys.query_store_runtime_stats AS rs
    WHERE rs.plan_id = l.ForcedPlanID
      AND rs.last_execution_time >= l.ForcedDate
) AS x
ORDER BY l.ForcedDate DESC;
GO
```

**Resultado esperado:**

```text
(1 row affected)

LogID ObjectName                   QueryID ForcedPlanID RegressedPlanID ForcedPlanMaxReads RegressedPlanMaxReads ImprovementPct ...
1     Lab.usp_ProductSalesHistory  1       1            2               ~1930              ~36800                ~94.8          ...
```

**Verificación:** `ImprovementPct` debe superar el 90 % y `is_forced_plan = 1`. Ejecute `EXEC Lab.usp_ProductSalesHistory @ProductID = 870;` un par de veces y repita la consulta de auditoría: `executions_since_logged` aumentará cuando Query Store registre las nuevas ejecuciones.

### 16. Limpiar el laboratorio

> **Qué hace:**
> 1. Quita el forzado y los hints de la consulta del laboratorio.
> 2. Elimina el procedimiento, la bitácora y el esquema `Lab`.
> 3. Reactiva PSP.
> 4. Deja Query Store con la configuración predeterminada de SQL Server 2022/2025.
> 5. Verifica que no queda ningún objeto del laboratorio.
>
> **Qué leer en el resultado:** `lab_objects = 0`, `lab_schema = 0`, `forced_plans = 0` y `PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = 1`.
>
> **Por qué en este orden:** el forzado y los hints se localizan por `OBJECT_ID` del procedimiento, así que deben retirarse **antes** de eliminarlo. Si no, quedarían planes forzados huérfanos en Query Store. El esquema solo puede eliminarse cuando está vacío.
>
> Si en el procedimiento 2 la base tenía otra configuración, ajuste el último `ALTER DATABASE` con los valores que anotó. Como alternativa, restaure el respaldo de `AdventureWorks2022`.

```sql
USE AdventureWorks2022;
GO
-- 1. Quitar forzados y hints de la consulta del laboratorio
DECLARE @query_id bigint, @plan_id bigint;

DECLARE forced CURSOR LOCAL FAST_FORWARD FOR
    SELECT p.query_id, p.plan_id
    FROM sys.query_store_plan AS p
    INNER JOIN sys.query_store_query AS q
        ON q.query_id = p.query_id
    WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory')
      AND p.is_forced_plan = 1;
OPEN forced;
FETCH NEXT FROM forced INTO @query_id, @plan_id;
WHILE @@FETCH_STATUS = 0
BEGIN
    EXEC sys.sp_query_store_unforce_plan @query_id = @query_id, @plan_id = @plan_id;
    FETCH NEXT FROM forced INTO @query_id, @plan_id;
END;
CLOSE forced;
DEALLOCATE forced;

DECLARE hinted CURSOR LOCAL FAST_FORWARD FOR
    SELECT h.query_id
    FROM sys.query_store_query_hints AS h
    INNER JOIN sys.query_store_query AS q
        ON q.query_id = h.query_id
    WHERE q.object_id = OBJECT_ID(N'Lab.usp_ProductSalesHistory');
OPEN hinted;
FETCH NEXT FROM hinted INTO @query_id;
WHILE @@FETCH_STATUS = 0
BEGIN
    EXEC sys.sp_query_store_clear_hints @query_id = @query_id;
    FETCH NEXT FROM hinted INTO @query_id;
END;
CLOSE hinted;
DEALLOCATE hinted;
GO
-- 2. Eliminar los objetos del laboratorio
DROP PROCEDURE IF EXISTS Lab.usp_ProductSalesHistory;
DROP TABLE     IF EXISTS Lab.PlanForcingLog;
DROP SCHEMA    IF EXISTS Lab;
GO
-- 3. Reactivar Parameter Sensitive Plan optimization
ALTER DATABASE SCOPED CONFIGURATION SET PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = ON;
GO
-- 4. Configuración predeterminada de Query Store (SQL Server 2022/2025)
ALTER DATABASE CURRENT SET QUERY_STORE
(
    OPERATION_MODE              = READ_WRITE,
    QUERY_CAPTURE_MODE          = AUTO,
    INTERVAL_LENGTH_MINUTES     = 60,
    DATA_FLUSH_INTERVAL_SECONDS = 900,
    MAX_STORAGE_SIZE_MB         = 1000,
    CLEANUP_POLICY              = (STALE_QUERY_THRESHOLD_DAYS = 30),
    SIZE_BASED_CLEANUP_MODE     = AUTO,
    MAX_PLANS_PER_QUERY         = 200,
    WAIT_STATS_CAPTURE_MODE     = ON
);
GO
-- 5. Verificación final
SELECT (SELECT COUNT(*) FROM sys.objects AS o
        INNER JOIN sys.schemas AS s ON s.schema_id = o.schema_id
        WHERE s.name = N'Lab')                                              AS lab_objects,
       (SELECT COUNT(*) FROM sys.schemas WHERE name = N'Lab')               AS lab_schema,
       (SELECT COUNT(*) FROM sys.query_store_plan WHERE is_forced_plan = 1) AS forced_plans,
       (SELECT CAST(value AS int) FROM sys.database_scoped_configurations
        WHERE name = N'PARAMETER_SENSITIVE_PLAN_OPTIMIZATION')              AS psp_enabled;

SELECT actual_state_desc, query_capture_mode_desc, interval_length_minutes, max_storage_size_mb
FROM sys.database_query_store_options;
GO
```

**Resultado esperado:**

```text
lab_objects lab_schema forced_plans psp_enabled
0           0          0            1

actual_state_desc query_capture_mode_desc interval_length_minutes max_storage_size_mb
READ_WRITE        AUTO                    60                      1000
```

**Verificación:** En Object Explorer, actualice **AdventureWorks2022** y confirme que ya no existen `Lab.usp_ProductSalesHistory`, `Lab.PlanForcingLog` ni el esquema `Lab`. Si activó **Discard results after execution**, desactívela en **Query > Query Options... > Results > Grid**.

## Conclusiones del laboratorio

- El **parameter sniffing** no es un error: es reutilizar un plan compilado con un valor no representativo. Se vuelve un problema cuando los datos están sesgados, como `ProductID` en `Sales.SalesOrderDetail`.
- **Query Store** conserva el historial de planes y métricas de cada consulta. Permite demostrar la regresión con cifras (procedimiento 8) y ver cuándo cambió el plan.
- **Forzar un plan** es inmediato, reversible y sobrevive a recompilaciones. Su costo es renunciar al plan óptimo para algunos valores; aquí, 897 pasa de unas 25 a unas 1 400 lecturas.
- **Query Store hints** (`RECOMPILE`, `OPTIMIZE FOR`, `MAXDOP`...) permiten corregir sin tocar el código, a cambio de su propio costo, como la CPU de compilación.
- **PSP optimization** (compatibilidad 160 o superior) es la solución automática de SQL Server 2022/2025 para este patrón. Evalúela antes de forzar planes manualmente.
- Toda decisión de forzado debe **documentarse y revisarse** periódicamente con `force_failure_count` y el rendimiento real.

## Solución de problemas

| Síntoma | Causa probable | Solución |
| --- | --- | --- |
| `actual_state_desc` es `READ_ONLY` o `ERROR`. | Query Store alcanzó `MAX_STORAGE_SIZE_MB` o hubo un error interno (`readonly_reason`). | Amplíe `MAX_STORAGE_SIZE_MB`, ejecute `ALTER DATABASE CURRENT SET QUERY_STORE CLEAR` si procede y vuelva a `OPERATION_MODE = READ_WRITE`. |
| El procedimiento no aparece en las vistas de Query Store. | El modo de captura no es `ALL` o aún no se ejecutó. | Revise el procedimiento 3. Ejecute `EXEC sp_query_store_flush_db;` para volcar a disco los datos en memoria y vuelva a consultar. |
| El procedimiento 8 muestra un solo plan. | PSP sigue activo, o la primera llamada tras `sp_recompile` no fue con 897. | Compruebe `PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = 0` y repita el procedimiento 7 respetando el orden 897 → 870. |
| Aparecen planes con `plan_shape = Otro`. | Con PSP activo se crean variantes de plan (dispatcher). | Desactive PSP (procedimiento 3), ejecute `ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;` y repita desde el procedimiento 6. |
| **Regressed Queries** no muestra datos. | Las ventanas Recent e History se solapan o no cubren los procedimientos 6 y 7. | Configure Recent desde la hora del procedimiento 7 e History como `Last hour` (procedimiento 9). |
| `sp_query_store_force_plan` falla o `force_failure_count > 0`. | El plan referencia un objeto que ya no existe (por ejemplo, un índice eliminado) o el `plan_id` no pertenece al `query_id`. | Revise `last_force_failure_reason_desc`, recree el índice o elija otro plan válido. |
| `sp_query_store_set_hints` no existe. | La instancia es anterior a SQL Server 2022. | Omita el procedimiento 12; el resto del laboratorio funciona igual. |
| SSMS se vuelve lento durante la carga. | Los resultados de miles de filas se dibujan en la cuadrícula. | Active **Discard results after execution** (procedimiento 6). |
| No es posible conectarse por RDP a `65318-SQL-SRV`. | La VM está detenida o el puerto 3389 está bloqueado. | Inicie la VM desde el portal de Azure y revise las reglas de red del NSG. |
