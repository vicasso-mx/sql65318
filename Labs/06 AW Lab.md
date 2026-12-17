# Laboratorio 6. Diagnóstico de parameter sniffing y concesiones de memoria (AdventureWorks2025)

**Objetivo.** Diagnosticar problemas de *parameter sniffing* que afectan el rendimiento de las consultas, implementar técnicas para estabilizar los planes, analizar problemas de concesión de memoria y aprovechar las características de procesamiento adaptativo para optimizar la ejecución de consultas en SQL Server 2025, usando los datos de ventas de `AdventureWorks2025`.

**Tiempo estimado.** 60 minutos.

**Plataforma.** Portal de Azure con una VM de Windows Server que ejecuta SQL Server 2025 y SSMS 22.

## Requisitos previos

- Acceso al portal de Azure con una suscripción activa.
- VM `65318-SQL-SRV` en ejecución y accesible mediante RDP.
- SQL Server Management Studio 22 instalado en la VM.
- Permisos de `sysadmin` en la instancia de SQL Server.
- Base de datos `AdventureWorks2025` restaurada en la instancia.
- Unos 400 MB libres en el disco de datos de `AdventureWorks2025` para la tabla del laboratorio.

> **Importante.** Este laboratorio cambia la configuración de `AdventureWorks2025` (nivel de compatibilidad, Query Store y configuraciones con ámbito de base de datos), vacía Query Store y crea objetos en el esquema `Lab06`. El procedimiento 16 lo deja todo como estaba. Si lo prefiere, al terminar restaure el respaldo de la base de datos.

## Escenario de negocio

El área comercial de AdventureWorks consulta las líneas de pedido **por producto**. La distribución de los datos es muy desigual:

| Producto | Qué es | Líneas en `Lab06.OrderLines` |
| --- | --- | --- |
| 870 | *Water Bottle - 30 oz.*, el producto más vendido, además en campaña promocional | ≈ 328 000 (≈ 22 %) |
| 707 | *Sport-100 Helmet, Red*, un producto de venta media | ≈ 31 000 |
| 897 | *LL Touring Frame - Blue, 58*, un producto que casi no se vende | ≈ 20 |

La misma consulta y el mismo procedimiento almacenado sirven a los tres productos. Unas veces el informe responde al instante y otras tarda mucho, según qué producto se consultó primero después de un reinicio. En este laboratorio reproducirá el problema, lo diagnosticará y aplicará las soluciones habituales.

### Equivalencia con el laboratorio original

| Laboratorio original | Este laboratorio |
| --- | --- |
| Base `ParameterSniffingLab` | `AdventureWorks2025`, esquema `Lab06` |
| `dbo.Orders` (100 000 filas sintéticas) | `Lab06.OrderLines` (≈ 1,5 millones de filas a partir de `Sales.SalesOrderHeader`, `Sales.SalesOrderDetail` y `Production.Product`) |
| `CustomerID = 1` (95 % de las filas) | `ProductID = 870` (≈ 22 % de las filas) |
| `CustomerID = 1000` (5 filas) | `ProductID = 897` (≈ 20 filas) |
| Índice cubriente sobre `CustomerID` | Índice **no cubriente** sobre `ProductID` (vea el procedimiento 3) |
| `OrderAmount` / `@MinAmount` | `LineTotal` / `@MinLineTotal` |

## Cómo leer las fichas

Antes de cada bloque SQL hay una ficha breve:

> **Qué hace:** acción del script.
> **Qué leer en el resultado:** columnas o mensajes relevantes.
> **Por qué:** motivo del paso y, cuando aplica, por qué se usa `JOIN`, `CROSS APPLY` u `OUTER APPLY`.

Cada bloque empieza con un comentario `-- [Paso N] …` que coincide con el script de la carpeta `ScriptsSQL` (`06 XXAW.sql`).

## Procedimientos

### 1. Conectarse a la VM del laboratorio y abrir SQL Server Management Studio

1. Abra **Conexión a Escritorio remoto** en su equipo local.
2. Escriba el nombre de la VM, `65318-SQL-SRV.cloudapp.azure.com`.
3. Haga clic en **Connect** e introduzca las credenciales de la VM de Azure.
4. Cuando se haya conectado a la VM, abra el menú **Start** y busque SSMS.
5. Abra Microsoft SQL Server Management Studio 22.
6. En **Connect to Server**, configure la conexión con estos valores.
   - **Server type** → `Database Engine`
   - **Server name** → `localhost`
   - **Authentication** → `Windows Authentication`
7. Haga clic en **Connect**.
8. Haga clic en **New Query** y active **Include Actual Execution Plan** (**Ctrl+M**). Use esta misma ventana durante todo el laboratorio.
9. Ejecute la consulta siguiente y **anote** el nivel de compatibilidad y el estado de Query Store. Los necesitará en el procedimiento 16.

> **Qué hace:** muestra la versión de SQL Server y la configuración actual de `AdventureWorks2025`.
>
> **Qué leer en el resultado:**
> - `product_major_version`: 17 = SQL Server 2025.
> - `compatibility_level` e `is_query_store_on`: valores iniciales que se restaurarán al final.
> - `recovery_model_desc`: con `SIMPLE`, la carga del procedimiento 3 genera poco registro de transacciones.
>
> **Por qué:** el laboratorio cambia esta configuración. Anotarla permite devolver la base a su estado original.

```sql
-- [Paso 1] Verificar AdventureWorks2025 y anotar su configuración inicial
SELECT SERVERPROPERTY('ProductVersion') AS product_version,
       SERVERPROPERTY('ProductMajorVersion') AS product_major_version,
       SERVERPROPERTY('Edition') AS edition;

SELECT name,
       compatibility_level,
       is_query_store_on,
       recovery_model_desc,
       state_desc
FROM sys.databases
WHERE name = N'AdventureWorks2025';
```

**Resultado esperado**

```text
product_version  product_major_version  edition
17.0.xxxx.x      17                     Developer Edition (64-bit)

name                compatibility_level  is_query_store_on  recovery_model_desc  state_desc
AdventureWorks2025  170                  0 o 1              SIMPLE               ONLINE
```

**Verificación.** En **Object Explorer**, expanda **Databases** y confirme que `AdventureWorks2025` aparece y puede acceder a ella. Anote `compatibility_level` e `is_query_store_on`.

### 2. Preparar AdventureWorks2025: compatibilidad, Query Store y línea base sin procesamiento adaptativo

> **Qué hace:**
> 1. Fija el nivel de compatibilidad en 170 (SQL Server 2025).
> 2. Habilita Query Store con intervalos de 1 minuto y lo vacía para que solo contenga datos del laboratorio.
> 3. Crea el esquema `Lab06`.
> 4. **Desactiva temporalmente** cuatro características del procesamiento inteligente de consultas (IQP).
>
> **Qué leer en el resultado:**
> - `actual_state_desc` = `READ_WRITE` y `query_capture_mode_desc` = `ALL`.
> - Las cuatro configuraciones con `value = 0`.
>
> **Por qué:** con el nivel 170, SQL Server 2025 corrige solo parte de los problemas de este laboratorio:
> - **PSP** (*Parameter Sensitive Plan optimization*) crea un plan distinto por rango de valores.
> - **Memory grant feedback** corrige las concesiones de memoria y guarda la corrección en Query Store.
> - **Batch mode on rowstore** cambia los operadores y las concesiones.
>
> Para **ver** el problema, primero se trabaja sin ellas (procedimientos 5 a 9). En el procedimiento 10 se reactivan y se comprueba cómo resuelven automáticamente lo que antes se resolvía a mano.
>
> `INTERVAL_LENGTH_MINUTES = 1` y `DATA_FLUSH_INTERVAL_SECONDS = 60` hacen que las estadísticas de Query Store se separen por minuto. Así el análisis del procedimiento 13 muestra la evolución entre ejecuciones.

```sql
-- [Paso 2] Preparar AdventureWorks2025: compatibilidad, Query Store, esquema y línea base sin IQP
USE master;
GO
ALTER DATABASE AdventureWorks2025 SET COMPATIBILITY_LEVEL = 170;
GO
-- Enable Query Store with settings optimized for troubleshooting
ALTER DATABASE AdventureWorks2025
SET QUERY_STORE = ON
(
    OPERATION_MODE = READ_WRITE,
    CLEANUP_POLICY = (STALE_QUERY_THRESHOLD_DAYS = 30),
    DATA_FLUSH_INTERVAL_SECONDS = 60,
    INTERVAL_LENGTH_MINUTES = 1,
    MAX_STORAGE_SIZE_MB = 1024,
    QUERY_CAPTURE_MODE = ALL,
    SIZE_BASED_CLEANUP_MODE = AUTO
);
GO
-- Start with an empty Query Store (only lab data from now on)
ALTER DATABASE AdventureWorks2025 SET QUERY_STORE CLEAR;
GO
USE AdventureWorks2025;
GO
IF SCHEMA_ID(N'Lab06') IS NULL
    EXEC (N'CREATE SCHEMA Lab06 AUTHORIZATION dbo;');
GO
-- Baseline without Intelligent Query Processing (re-enabled in step 10)
ALTER DATABASE SCOPED CONFIGURATION SET PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = OFF;
ALTER DATABASE SCOPED CONFIGURATION SET ROW_MODE_MEMORY_GRANT_FEEDBACK = OFF;
ALTER DATABASE SCOPED CONFIGURATION SET BATCH_MODE_MEMORY_GRANT_FEEDBACK = OFF;
ALTER DATABASE SCOPED CONFIGURATION SET BATCH_MODE_ON_ROWSTORE = OFF;
GO
-- Verify
SELECT actual_state_desc,
       readonly_reason,
       current_storage_size_mb,
       query_capture_mode_desc,
       interval_length_minutes
FROM sys.database_query_store_options;

SELECT name, value, is_value_default
FROM sys.database_scoped_configurations
WHERE name IN (N'PARAMETER_SENSITIVE_PLAN_OPTIMIZATION',
               N'ROW_MODE_MEMORY_GRANT_FEEDBACK',
               N'BATCH_MODE_MEMORY_GRANT_FEEDBACK',
               N'BATCH_MODE_ON_ROWSTORE')
ORDER BY name;
```

**Resultado esperado**

```text
actual_state_desc  readonly_reason  current_storage_size_mb  query_capture_mode_desc  interval_length_minutes
READ_WRITE         0                0                        ALL                      1

name                                   value  is_value_default
BATCH_MODE_MEMORY_GRANT_FEEDBACK       0      0
BATCH_MODE_ON_ROWSTORE                 0      0
PARAMETER_SENSITIVE_PLAN_OPTIMIZATION  0      0
ROW_MODE_MEMORY_GRANT_FEEDBACK         0      0
```

**Verificación.** En **Object Explorer**, actualice `AdventureWorks2025` y confirme que aparece la carpeta **Query Store** y que el esquema `Lab06` aparece en **Security > Schemas**.

### 3. Crear una tabla de prueba con una distribución de datos sesgada a partir de los datos de ventas

`Sales.SalesOrderDetail` ya tiene un sesgo natural: el producto 870 aparece en ≈ 4 700 líneas y el 897 en 2. Con 121 000 filas, sin embargo, las diferencias de lecturas y de memoria son pequeñas. Para que se noten, se construye una tabla mayor con los mismos datos.

1. Cree y cargue la tabla.

> **Qué hace:**
> 1. Crea `Lab06.OrderLines`, una tabla desnormalizada con el pedido (`SalesOrderHeader`), la línea (`SalesOrderDetail`) y el nombre del producto (`Product`).
> 2. Inserta **10 copias** de todas las líneas de venta (≈ 1,2 millones). Cada copia desplaza `SalesOrderID` y `OrderDate` para que no se repitan.
> 3. Simula una **campaña promocional** del producto 870 con 60 copias más de sus líneas (≈ 281 000 filas).
> 4. Crea un índice **no cubriente** sobre `ProductID` y actualiza las estadísticas con `FULLSCAN`.
>
> **Qué leer en el resultado:** solo mensajes de filas afectadas. La carga tarda entre 15 y 60 segundos.
>
> **Por qué:**
> - **`INNER JOIN`** entre las tres tablas: cada línea de detalle necesita la fecha, el cliente y el estado de su pedido, y el nombre de su producto. Todas las líneas tienen pedido y producto, así que no se pierde ninguna.
> - **`CROSS JOIN`** con la lista `(0)…(9)`: multiplica cada fila por 10. Es la forma más simple de generar copias sin bucles.
> - **Índice no cubriente:** el laboratorio original usa un índice con `INCLUDE`. Con un índice cubriente, un *Index Seek* es bueno para cualquier valor y el *parameter sniffing* apenas se nota. Con un índice solo sobre `ProductID`, el plan ideal **cambia según el valor**: pocas filas → *Index Seek* + *Key Lookup*; muchas filas → *Clustered Index Scan*. Ese es el escenario real que hace daño.
> - **`OrderDetails`**: columna ancha (nombre del producto, número de seguimiento y relleno) que encarece los ordenamientos del procedimiento 9.
> - **`WITH (TABLOCK)`**: con el modelo de recuperación `SIMPLE`, la primera carga en la tabla vacía se registra de forma mínima y es más rápida.

```sql
-- [Paso 3] Crear y cargar Lab06.OrderLines con distribución sesgada
USE AdventureWorks2025;
GO
DROP TABLE IF EXISTS Lab06.OrderLines;
GO
CREATE TABLE Lab06.OrderLines
(
    OrderLineID  INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_OrderLines PRIMARY KEY CLUSTERED,
    SalesOrderID INT           NOT NULL,
    CustomerID   INT           NOT NULL,
    ProductID    INT           NOT NULL,
    OrderDate    DATETIME      NOT NULL,
    OrderQty     SMALLINT      NOT NULL,
    LineTotal    DECIMAL(19,2) NOT NULL,
    Status       VARCHAR(20)   NOT NULL,
    OrderDetails VARCHAR(500)  NOT NULL
);
GO
-- 10 copies of every sales order line (natural skew of ProductID)
INSERT INTO Lab06.OrderLines WITH (TABLOCK)
    (SalesOrderID, CustomerID, ProductID, OrderDate, OrderQty, LineTotal, Status, OrderDetails)
SELECT
    h.SalesOrderID + n.n * 1000000,
    h.CustomerID,
    d.ProductID,
    DATEADD(YEAR, -n.n, h.OrderDate),
    d.OrderQty,
    CAST(d.LineTotal AS DECIMAL(19,2)),
    CASE (d.SalesOrderDetailID + n.n) % 3
        WHEN 0 THEN 'Pending'
        WHEN 1 THEN 'Shipped'
        ELSE 'Delivered'
    END,
    CAST(CONCAT(p.Name, ' | ', ISNULL(d.CarrierTrackingNumber, 'N/A'), ' | ',
                REPLICATE('Order details here ', 5)) AS VARCHAR(500))
FROM Sales.SalesOrderHeader AS h
INNER JOIN Sales.SalesOrderDetail AS d
    ON d.SalesOrderID = h.SalesOrderID
INNER JOIN Production.Product AS p
    ON p.ProductID = d.ProductID
CROSS JOIN (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) AS n(n);
GO
-- Promotional campaign: 60 extra copies of product 870 lines (extreme skew)
INSERT INTO Lab06.OrderLines WITH (TABLOCK)
    (SalesOrderID, CustomerID, ProductID, OrderDate, OrderQty, LineTotal, Status, OrderDetails)
SELECT
    h.SalesOrderID + 10000000 + c.n * 100000,
    h.CustomerID,
    d.ProductID,
    DATEADD(DAY, -c.n, h.OrderDate),
    d.OrderQty,
    CAST(d.LineTotal AS DECIMAL(19,2)),
    CASE (d.SalesOrderDetailID + c.n) % 3
        WHEN 0 THEN 'Pending'
        WHEN 1 THEN 'Shipped'
        ELSE 'Delivered'
    END,
    CAST(CONCAT(p.Name, ' | ', ISNULL(d.CarrierTrackingNumber, 'N/A'), ' | ',
                REPLICATE('Promo order line ', 5)) AS VARCHAR(500))
FROM Sales.SalesOrderHeader AS h
INNER JOIN Sales.SalesOrderDetail AS d
    ON d.SalesOrderID = h.SalesOrderID
INNER JOIN Production.Product AS p
    ON p.ProductID = d.ProductID
CROSS JOIN (SELECT TOP (60) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS n
            FROM sys.all_objects) AS c
WHERE d.ProductID = 870;
GO
-- Non-covering index on ProductID (on purpose)
CREATE NONCLUSTERED INDEX IX_OrderLines_ProductID
ON Lab06.OrderLines (ProductID);
GO
-- Statistics used by step 9
CREATE STATISTICS st_OrderLines_LineTotal
ON Lab06.OrderLines (LineTotal) WITH FULLSCAN;
GO
UPDATE STATISTICS Lab06.OrderLines WITH FULLSCAN;
GO
```

2. Compruebe la distribución de los datos.

> **Qué hace:** cuenta las filas, muestra los 5 productos con más y con menos líneas (más 707, 870 y 897) y el tamaño de cada índice.
>
> **Qué leer en el resultado:**
> - `total_rows` ≈ 1,5 millones y `distinct_products` ≈ 266.
> - `ProductID` 870 con ≈ 22 % de las filas; 897 con ≈ 20.
> - `used_page_count` del índice clúster: es el número de lecturas que cuesta **recorrer toda la tabla**. Úselo como referencia en los procedimientos siguientes.
>
> **Por qué:** `ROW_NUMBER()` en ambas direcciones permite ver los extremos de la distribución en una sola consulta. El `INNER JOIN` entre `sys.dm_db_partition_stats` y `sys.indexes` añade el nombre de cada índice a sus contadores de páginas.

```sql
-- [Paso 3] Verificar la distribución de Lab06.OrderLines
USE AdventureWorks2025;
GO
SELECT COUNT_BIG(*) AS total_rows,
       COUNT(DISTINCT ProductID) AS distinct_products
FROM Lab06.OrderLines;

SELECT ProductID, OrderLines, PercentOfTotal
FROM (
    SELECT ProductID,
           COUNT(*) AS OrderLines,
           CAST(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER () AS DECIMAL(5,2)) AS PercentOfTotal,
           ROW_NUMBER() OVER (ORDER BY COUNT(*) DESC) AS rn_desc,
           ROW_NUMBER() OVER (ORDER BY COUNT(*) ASC)  AS rn_asc
    FROM Lab06.OrderLines
    GROUP BY ProductID
) AS x
WHERE rn_desc <= 5 OR rn_asc <= 5 OR ProductID IN (707, 870, 897)
ORDER BY OrderLines DESC;

SELECT i.name AS index_name,
       i.type_desc,
       ps.row_count,
       ps.used_page_count,
       ps.used_page_count * 8 / 1024 AS used_mb
FROM sys.dm_db_partition_stats AS ps
INNER JOIN sys.indexes AS i
    ON i.object_id = ps.object_id
   AND i.index_id = ps.index_id
WHERE ps.object_id = OBJECT_ID(N'Lab06.OrderLines');
```

**Resultado esperado**

```text
total_rows  distinct_products
1494450     266

ProductID  OrderLines  PercentOfTotal
870        328160      21.96
712        33820       2.26
873        32540       2.18
...
707        30830       2.06
...
897        20          0.00
...

index_name               type_desc     row_count  used_page_count  used_mb
PK_OrderLines            CLUSTERED     1494450    30000 - 40000    230 - 320
IX_OrderLines_ProductID  NONCLUSTERED  1494450    2500 - 3500      20 - 30
```

Los valores exactos pueden variar ligeramente según la versión de los datos de `AdventureWorks2025`.

**Verificación.** Confirme que 870 es el producto con más filas y que 897 tiene menos de 100. Si su copia de la base de datos da otros valores, use en el resto del laboratorio el producto con más filas en lugar de 870 y uno con menos de 50 filas en lugar de 897.

### 4. Crear un procedimiento almacenado para demostrar el parameter sniffing

> **Qué hace:** crea `Lab06.GetOrdersByProduct`, que devuelve las líneas de un producto ordenadas por fecha descendente.
>
> **Qué leer en el resultado:** `Commands completed successfully.` y un `object_id` distinto de `NULL`.
>
> **Por qué:** SQL Server compila el procedimiento la primera vez que se ejecuta, con el valor de `@ProductID` de esa ejecución (*sniffing*), y reutiliza ese plan para todos los valores posteriores.

```sql
-- [Paso 4] Crear el procedimiento Lab06.GetOrdersByProduct
USE AdventureWorks2025;
GO
CREATE OR ALTER PROCEDURE Lab06.GetOrdersByProduct
    @ProductID INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT OrderLineID, SalesOrderID, CustomerID, OrderDate, LineTotal, Status
    FROM Lab06.OrderLines
    WHERE ProductID = @ProductID
    ORDER BY OrderDate DESC;
END;
GO
SELECT OBJECT_ID(N'Lab06.GetOrdersByProduct') AS procedure_object_id;
```

**Resultado esperado**

```text
Commands completed successfully.

procedure_object_id
(un número entero)
```

**Verificación.** En **Object Explorer**, expanda **Programmability > Stored Procedures** y confirme que aparece `Lab06.GetOrdersByProduct`.

### 5. Vaciar la caché de planes y ejecutar primero el procedimiento para un conjunto pequeño

> **Qué hace:** vacía la caché de planes de la base de datos, activa las estadísticas de E/S y de tiempo, ejecuta el procedimiento con el producto 897 y consulta las métricas del plan en caché.
>
> **Qué leer en el resultado:**
> - Pestaña **Messages**: `logical reads` de `OrderLines` y `CPU time`.
> - `compiled_value`: el valor con que se compiló el plan, `(897)`.
> - `estimated_rows`: filas estimadas por el optimizador.
> - `last_rows` / `last_logical_reads`: filas y lecturas reales de la última ejecución.
> - `last_grant_kb` / `last_used_grant_kb` / `last_spills`: memoria concedida, memoria usada y *spills* a `tempdb`.
>
> **Por qué:**
> - **`CROSS APPLY` con `dm_exec_sql_text` y `dm_exec_query_plan`:** son funciones que reciben un *handle* de cada fila de `dm_exec_query_stats`. `CROSS APPLY` las llama por cada fila y descarta las que no devuelven texto o plan.
> - **`st.objectid` y `st.dbid`** filtran por el procedimiento exacto. Es más fiable que `LIKE '%nombre%'`, que también encuentra la propia consulta de diagnóstico.
> - **`.value()` sobre el XML del plan** extrae atributos sin abrirlo: `ParameterCompiledValue` y `StatementEstRows`.

```sql
-- [Paso 5] Vaciar la caché y ejecutar primero con un producto de pocas filas (897)
USE AdventureWorks2025;
GO
-- Clear procedure cache to start fresh
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
SET STATISTICS IO ON;
SET STATISTICS TIME ON;
GO
-- Execute with ProductID 897 (about 20 rows)
EXEC Lab06.GetOrdersByProduct @ProductID = 897;
GO
-- Capture the cached plan details
SELECT
    qs.execution_count,
    qs.last_rows,
    qs.last_logical_reads,
    qs.total_logical_reads / qs.execution_count AS avg_logical_reads,
    qs.last_worker_time / 1000.0 AS last_cpu_ms,
    qs.last_grant_kb,
    qs.last_used_grant_kb,
    qs.last_spills,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:ParameterList/p:ColumnReference/@ParameterCompiledValue)[1]', 'varchar(20)') AS compiled_value,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:StmtSimple/@StatementEstRows)[1]', 'float') AS estimated_rows,
    qp.query_plan
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) AS qp
WHERE st.objectid = OBJECT_ID(N'Lab06.GetOrdersByProduct')
  AND st.dbid = DB_ID();
GO
```

**Resultado esperado**

El procedimiento devuelve ≈ 20 filas. En **Messages**:

```text
Table 'OrderLines'. Scan count 1, logical reads 60-100, physical reads 0 ...
SQL Server Execution Times:
   CPU time = 0 ms,  elapsed time = 0-5 ms.
```

```text
execution_count  last_rows  last_logical_reads  last_grant_kb  last_spills  compiled_value  estimated_rows
1                20         60-100              1024 aprox.    0            (897)           20
```

**Verificación.** En la pestaña **Execution plan**, confirme que el plan contiene **Index Seek** sobre `IX_OrderLines_ProductID`, **Key Lookup** sobre `PK_OrderLines` y **Sort**. **Estimated Number of Rows** debe ser cercano a las ≈ 20 filas reales. Es el plan ideal para un producto con pocas ventas.

### 6. Ejecutar el procedimiento para un conjunto grande con el plan en caché

Ejecute ahora el procedimiento con el producto 870, que concentra ≈ 328 000 filas. **No vacíe la caché** entre los procedimientos 5 y 6.

> **Qué hace:** ejecuta el procedimiento con 870 reutilizando el plan compilado para 897 y vuelve a consultar las métricas.
>
> **Qué leer en el resultado:**
> - `logical reads` en **Messages**: compárelo con `used_page_count` del índice clúster (procedimiento 3).
> - `execution_count` = 2 y `compiled_value` sigue siendo `(897)`.
> - `last_spills` > 0.
>
> **Por qué:** el plan se compiló para ≈ 20 filas:
> - Hace un **Key Lookup por cada fila**: ≈ 328 000 búsquedas de 3-4 páginas cada una, frente a ≈ 35 000 páginas de recorrer la tabla entera.
> - La memoria del **Sort** se reservó para 20 filas. Ordenar 328 000 obliga a escribir en `tempdb` (*spill*).
>
> El *parameter sniffing* provoca así **dos** problemas a la vez: un plan de acceso inadecuado y una concesión de memoria insuficiente.
>
> El tiempo `elapsed` incluye lo que tarda SSMS en recibir y mostrar las filas. Para comparar ejecuciones, use `logical reads` y `CPU time`.

```sql
-- [Paso 6] Ejecutar con el producto de muchas filas (870) reutilizando el plan en caché
USE AdventureWorks2025;
GO
-- Execute with ProductID 870 (about 328,000 rows) using the SAME cached plan
EXEC Lab06.GetOrdersByProduct @ProductID = 870;
GO
-- Check performance metrics
SELECT
    qs.execution_count,
    qs.last_rows,
    qs.last_logical_reads,
    qs.total_logical_reads / qs.execution_count AS avg_logical_reads,
    qs.last_worker_time / 1000.0 AS last_cpu_ms,
    qs.last_grant_kb,
    qs.last_used_grant_kb,
    qs.last_spills,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:ParameterList/p:ColumnReference/@ParameterCompiledValue)[1]', 'varchar(20)') AS compiled_value,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:StmtSimple/@StatementEstRows)[1]', 'float') AS estimated_rows,
    qp.query_plan
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) AS qp
WHERE st.objectid = OBJECT_ID(N'Lab06.GetOrdersByProduct')
  AND st.dbid = DB_ID();
GO
```

**Resultado esperado**

El procedimiento devuelve ≈ 328 000 filas. En **Messages**:

```text
Table 'OrderLines'. Scan count 1, logical reads 1000000-1400000, physical reads 0 ...
SQL Server Execution Times:
   CPU time = 700-2000 ms,  elapsed time = 2000-6000 ms.
```

```text
execution_count  last_rows  last_logical_reads   last_grant_kb  last_spills  compiled_value  estimated_rows
2                328160     1000000-1400000      1024 aprox.    > 0          (897)           20
```

**Verificación.** En el plan real:

- Sigue apareciendo **Index Seek** + **Key Lookup**, con **Estimated Number of Rows** ≈ 20 y **Actual Number of Rows** ≈ 328 000.
- El operador **Sort** muestra un triángulo amarillo de advertencia. Al pasar el ratón por encima aparece *Operator used tempdb to spill data during execution*.
- En las propiedades del operador **SELECT** (F4), **Parameter List** muestra `Parameter Compiled Value = (897)` y `Parameter Runtime Value = (870)`.

La diferencia entre estimación y realidad confirma que se reutilizó un plan compilado para otro valor del parámetro.

### 7. Aplicar OPTION (RECOMPILE) para resolver el problema de parameter sniffing

> **Qué hace:** añade `OPTION (RECOMPILE)` a la consulta, ejecuta los dos productos y consulta Query Store.
>
> **Qué leer en el resultado:**
> - **Messages**: 897 vuelve a ≈ 60-100 lecturas; 870 baja a ≈ `used_page_count` del índice clúster (recorrido completo), sin *spill*.
> - Query Store: la versión `Con RECOMPILE` de la consulta tiene **dos planes** (`Seek + Key Lookup` y `Clustered Index Scan`), uno por valor, y `count_compiles` crece en cada ejecución.
>
> **Por qué:**
> - `RECOMPILE` compila la sentencia en cada ejecución con el valor real del parámetro. Cada valor obtiene su plan ideal, pero se paga CPU de compilación **siempre**. Es razonable en consultas poco frecuentes y costosas; no en consultas que se ejecutan miles de veces por minuto.
> - Query Store guarda cada plan generado aunque la caché no lo conserve. Por eso se usa para comprobar el efecto.
> - **`CROSS APPLY` con una expresión `CASE`** calcula una sola vez el tipo de acceso a partir del XML del plan, para poder agruparlo.
> - **`INNER JOIN`** entre `query_store_query`, `query_store_query_text`, `query_store_plan` y `query_store_runtime_stats`: cada consulta tiene su texto, sus planes y, por cada plan, estadísticas por intervalo.

```sql
-- [Paso 7] Aplicar OPTION (RECOMPILE) y comprobar los planes en Query Store
USE AdventureWorks2025;
GO
CREATE OR ALTER PROCEDURE Lab06.GetOrdersByProduct
    @ProductID INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT OrderLineID, SalesOrderID, CustomerID, OrderDate, LineTotal, Status
    FROM Lab06.OrderLines
    WHERE ProductID = @ProductID
    ORDER BY OrderDate DESC
    OPTION (RECOMPILE);
END;
GO
-- Clear cache and test again
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
-- Test with small dataset
EXEC Lab06.GetOrdersByProduct @ProductID = 897;
GO
-- Test with large dataset
EXEC Lab06.GetOrdersByProduct @ProductID = 870;
GO
-- One plan per parameter value, captured by Query Store
SELECT
    q.query_id,
    p.plan_id,
    CASE WHEN qt.query_sql_text LIKE N'%RECOMPILE%' THEN 'Con RECOMPILE' ELSE 'Original' END AS query_version,
    ap.access_pattern,
    p.count_compiles,
    SUM(rs.count_executions) AS executions,
    MAX(rs.max_rowcount) AS max_rows,
    MAX(rs.max_logical_io_reads) AS max_logical_reads,
    MAX(rs.max_cpu_time) / 1000.0 AS max_cpu_ms
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_query_text AS qt
    ON qt.query_text_id = q.query_text_id
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
INNER JOIN sys.query_store_runtime_stats AS rs
    ON rs.plan_id = p.plan_id
CROSS APPLY (SELECT CASE
                 WHEN p.query_plan LIKE N'%Lookup="1"%' THEN 'Seek + Key Lookup'
                 WHEN p.query_plan LIKE N'%Clustered Index Scan%' THEN 'Clustered Index Scan'
                 ELSE 'Otro'
             END AS access_pattern) AS ap
WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersByProduct')
GROUP BY q.query_id, p.plan_id,
         CASE WHEN qt.query_sql_text LIKE N'%RECOMPILE%' THEN 'Con RECOMPILE' ELSE 'Original' END,
         ap.access_pattern, p.count_compiles
ORDER BY q.query_id, p.plan_id;
GO
```

**Resultado esperado**

```text
-- Messages
897: Table 'OrderLines'. Scan count 1, logical reads 60-100
870: Table 'OrderLines'. Scan count 1-9, logical reads 30000-40000  (sin advertencia de spill)

query_id  plan_id  query_version  access_pattern        count_compiles  executions  max_rows  max_logical_reads
1         1        Original       Seek + Key Lookup     1               2           328160    1000000-1400000
2         2        Con RECOMPILE  Seek + Key Lookup     1               1           20        60-100
2         3        Con RECOMPILE  Clustered Index Scan  1               1           328160    30000-40000
```

Los identificadores pueden ser distintos. Lo importante es que la consulta `Con RECOMPILE` tiene un plan por cada valor.

**Verificación.** Revise los dos planes reales. Para 897: **Index Seek** + **Key Lookup**. Para 870: **Clustered Index Scan** (posiblemente con paralelismo), sin advertencia en el **Sort**. En ambos, **Estimated Number of Rows** se acerca a **Actual Number of Rows**.

### 8. Aplicar el hint OPTIMIZE FOR como alternativa

> **Qué hace:** crea dos variantes del procedimiento:
> - `_OptimizeFor`: compila **siempre** como si `@ProductID` fuera 870.
> - `_OptimizeUnknown`: compila con la **densidad media** de la columna, sin mirar el valor.
>
> Ejecuta cada una primero con 897 y después con 870, y compara los planes en caché.
>
> **Qué leer en el resultado:**
> - `compiled_value`: `(870)` en `_OptimizeFor` aunque la primera ejecución fue con 897; `NULL` en `_OptimizeUnknown`.
> - `estimated_rows`: ≈ 328 000 en `_OptimizeFor`; ≈ 5 600 (1 494 450 / 266 productos) en `_OptimizeUnknown`.
> - `min_logical_reads` / `max_logical_reads`: el costo para el valor pequeño y para el grande con el mismo plan.
>
> **Por qué:**
> - `OPTIMIZE FOR (@ProductID = 870)` hace el plan **predecible**: el *scan* sirve bien al producto grande y es aceptable para los pequeños (≈ 35 000 lecturas en lugar de ≈ 80, pero nunca 1 millón).
> - `OPTIMIZE FOR UNKNOWN` crea un plan para un producto "promedio". Según cómo compare ≈ 5 600 filas con el punto de inflexión entre *Seek + Lookup* y *Scan*, elegirá uno u otro. Ninguno es ideal para los extremos. Observe cuál eligió.
> - Se ejecuta primero el valor pequeño a propósito: el plan **no** depende del primer valor que llegue.

```sql
-- [Paso 8] Aplicar OPTIMIZE FOR (valor concreto y UNKNOWN)
USE AdventureWorks2025;
GO
CREATE OR ALTER PROCEDURE Lab06.GetOrdersByProduct_OptimizeFor
    @ProductID INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT OrderLineID, SalesOrderID, CustomerID, OrderDate, LineTotal, Status
    FROM Lab06.OrderLines
    WHERE ProductID = @ProductID
    ORDER BY OrderDate DESC
    OPTION (OPTIMIZE FOR (@ProductID = 870));
END;
GO
CREATE OR ALTER PROCEDURE Lab06.GetOrdersByProduct_OptimizeUnknown
    @ProductID INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT OrderLineID, SalesOrderID, CustomerID, OrderDate, LineTotal, Status
    FROM Lab06.OrderLines
    WHERE ProductID = @ProductID
    ORDER BY OrderDate DESC
    OPTION (OPTIMIZE FOR (@ProductID UNKNOWN));
END;
GO
-- Clear cache
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
-- Small value first on purpose
EXEC Lab06.GetOrdersByProduct_OptimizeFor @ProductID = 897;
EXEC Lab06.GetOrdersByProduct_OptimizeFor @ProductID = 870;
GO
EXEC Lab06.GetOrdersByProduct_OptimizeUnknown @ProductID = 897;
EXEC Lab06.GetOrdersByProduct_OptimizeUnknown @ProductID = 870;
GO
-- Compare cached plans
SELECT
    OBJECT_NAME(st.objectid, st.dbid) AS procedure_name,
    qs.execution_count,
    qs.min_logical_reads,
    qs.max_logical_reads,
    qs.max_spills,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:ParameterList/p:ColumnReference/@ParameterCompiledValue)[1]', 'varchar(20)') AS compiled_value,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:StmtSimple/@StatementEstRows)[1]', 'float') AS estimated_rows,
    qp.query_plan
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) AS qp
WHERE st.objectid IN (OBJECT_ID(N'Lab06.GetOrdersByProduct_OptimizeFor'),
                      OBJECT_ID(N'Lab06.GetOrdersByProduct_OptimizeUnknown'))
  AND st.dbid = DB_ID()
ORDER BY procedure_name;
GO
```

**Resultado esperado**

```text
procedure_name                      execution_count  min_logical_reads  max_logical_reads  compiled_value  estimated_rows
GetOrdersByProduct_OptimizeFor      2                30000-40000        30000-40000        (870)           328160
GetOrdersByProduct_OptimizeUnknown  2                (depende del plan elegido)            NULL            5600 aprox.
```

Con `_OptimizeFor`, ambos valores usan el mismo *Clustered Index Scan*: rendimiento estable y sin *spills*. Con `_OptimizeUnknown`, si el plan es *Seek + Key Lookup*, 870 vuelve a sufrir (≈ 1 millón de lecturas y *spill*); si es *Scan*, se comporta como `_OptimizeFor`.

**Verificación.** Abra el XML del plan de `_OptimizeFor` (clic en `query_plan`), busque `ParameterCompiledValue` y compruebe que muestra `(870)`, aunque la primera ejecución fue con 897.

### 9. Simular y diagnosticar un problema de concesión de memoria en un ordenamiento

1. Provoque una concesión **insuficiente**.

> **Qué hace:**
> 1. Crea `Lab06.GetOrdersSorted`, que filtra por `LineTotal` y ordena por la columna ancha `OrderDetails`.
> 2. Muestra cuántas filas devuelve cada valor del parámetro.
> 3. Compila el plan con `@MinLineTotal = 20000` (pocas filas) y lo reutiliza con `1000` (cientos de miles de filas).
>
> **Qué leer en el resultado:**
> - `rows_over_20000` frente a `rows_over_1000`.
> - En la DMV, tras la segunda ejecución: `last_grant_kb` pequeño, `last_ideal_grant_kb` mucho mayor y `last_spills` > 0.
>
> **Por qué:**
> - La memoria de un **Sort** se reserva **antes** de ejecutar, a partir de las filas estimadas y del tamaño de cada fila (incluida `OrderDetails`, aunque no se devuelva).
> - Si se reservó para pocas filas y llegan muchas, el ordenamiento se completa en `tempdb`: *spill*.
> - El procedimiento devuelve columnas estrechas para no saturar SSMS, pero ordena por la columna ancha. El costo del ordenamiento se mantiene.
> - Las columnas de memoria de `sys.dm_exec_query_stats` (`*_grant_kb`, `*_spills`) dan el historial del plan en caché. `sys.dm_exec_query_memory_grants` solo muestra las concesiones de las consultas que están en ejecución.

```sql
-- [Paso 9] Provocar una concesión de memoria insuficiente (spill a tempdb)
USE AdventureWorks2025;
GO
-- Create procedure with sorting that may cause memory spills
CREATE OR ALTER PROCEDURE Lab06.GetOrdersSorted
    @MinLineTotal DECIMAL(19,2)
AS
BEGIN
    SET NOCOUNT ON;

    SELECT OrderLineID, ProductID, OrderDate, LineTotal, Status
    FROM Lab06.OrderLines
    WHERE LineTotal > @MinLineTotal
    ORDER BY OrderDetails, LineTotal;
END;
GO
-- How many rows for each parameter value?
SELECT SUM(CASE WHEN LineTotal > 20000 THEN 1 ELSE 0 END) AS rows_over_20000,
       SUM(CASE WHEN LineTotal > 1000  THEN 1 ELSE 0 END) AS rows_over_1000,
       COUNT(*) AS total_rows
FROM Lab06.OrderLines;
GO
-- Clear cache
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
SET STATISTICS IO ON;
SET STATISTICS TIME ON;
GO
-- Compile with a selective value: tiny memory grant
EXEC Lab06.GetOrdersSorted @MinLineTotal = 20000;
GO
-- Reuse with a non-selective value: the grant is too small
EXEC Lab06.GetOrdersSorted @MinLineTotal = 1000;
GO
-- Check memory grant and spills
SELECT
    qs.execution_count,
    qs.last_rows,
    qs.last_logical_reads,
    qs.last_grant_kb,
    qs.last_used_grant_kb,
    qs.last_ideal_grant_kb,
    qs.last_spills,
    qs.total_spills,
    qp.query_plan
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) AS qp
WHERE st.objectid = OBJECT_ID(N'Lab06.GetOrdersSorted')
  AND st.dbid = DB_ID();
GO
```

**Resultado esperado**

```text
rows_over_20000  rows_over_1000      total_rows
decenas-cientos  cientos de miles    1494450

execution_count  last_rows          last_grant_kb  last_used_grant_kb  last_ideal_grant_kb  last_spills  total_spills
2                cientos de miles   1024-2048      1024-2048           cientos de miles     > 0          > 0
```

**Verificación.** En el plan real de la segunda ejecución, localice el operador **Sort**. Debe mostrar el triángulo amarillo y, en sus propiedades (F4), **Warnings** con `SpillToTempDb` y el nivel de *spill*. En las propiedades del **SELECT**, despliegue **MemoryGrantInfo** y compare **GrantedMemory** con **MaxUsedMemory**.

2. Provoque ahora el caso contrario: una concesión **excesiva**.

> **Qué hace:** vacía la caché, compila con `1000` (concesión grande) y reutiliza el plan con `20000` (pocas filas).
>
> **Qué leer en el resultado:** `last_grant_kb` grande y `last_used_grant_kb` mínimo, sin *spills*.
>
> **Por qué:** una concesión excesiva no hace lenta a la propia consulta, pero **reserva memoria que otras consultas no pueden usar**. Con concurrencia, las demás esperan con `RESOURCE_SEMAPHORE`. Es el problema simétrico al *spill*.

```sql
-- [Paso 9] Provocar una concesión de memoria excesiva
USE AdventureWorks2025;
GO
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
-- Compile with a non-selective value: large memory grant
EXEC Lab06.GetOrdersSorted @MinLineTotal = 1000;
GO
-- Reuse with a selective value: most of the grant is wasted
EXEC Lab06.GetOrdersSorted @MinLineTotal = 20000;
GO
SELECT
    qs.execution_count,
    qs.last_rows,
    qs.last_grant_kb,
    qs.last_used_grant_kb,
    qs.last_ideal_grant_kb,
    qs.last_spills,
    qp.query_plan
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) AS qp
WHERE st.objectid = OBJECT_ID(N'Lab06.GetOrdersSorted')
  AND st.dbid = DB_ID();
GO
```

**Resultado esperado**

```text
execution_count  last_rows        last_grant_kb       last_used_grant_kb  last_spills
2                decenas-cientos  cientos de miles    1024 aprox.         0
```

**Verificación.** En el plan real de la segunda ejecución, el operador **SELECT** muestra un triángulo amarillo con la advertencia **Excessive Grant**: la concesión fue muy superior a la memoria usada.

### 10. Habilitar y verificar el procesamiento adaptativo de consultas en SQL Server 2025

> **Qué hace:** reactiva las cuatro características desactivadas en el procedimiento 2 y muestra el nivel de compatibilidad y el estado de las características de IQP relacionadas con este laboratorio.
>
> **Qué leer en el resultado:** nivel de compatibilidad 170 y todas las características con `value = 1` e `is_value_default = 1`.
>
> **Por qué:**
>
> | Característica | Nivel mínimo | Qué hace |
> | --- | --- | --- |
> | `PARAMETER_SENSITIVE_PLAN_OPTIMIZATION` | 160 | Varios planes en caché para una misma consulta parametrizada, según el rango de filas del valor. |
> | `ROW_MODE_MEMORY_GRANT_FEEDBACK` / `BATCH_MODE_MEMORY_GRANT_FEEDBACK` | 150 / 140 | Corrigen la concesión de memoria en ejecuciones posteriores. |
> | `MEMORY_GRANT_FEEDBACK_PERCENTILE_GRANT` | 160 | Ajusta la concesión con el historial de ejecuciones, no solo con la última. |
> | `MEMORY_GRANT_FEEDBACK_PERSISTENCE` | 140 | Guarda la corrección en Query Store para que sobreviva a la expulsión del plan de la caché. |
> | `BATCH_MODE_ON_ROWSTORE` | 150 | Permite el modo por lotes sin índices *columnstore*. |
>
> El laboratorio original indica que el nivel de SQL Server 2025 es 160. En realidad es **170**; el 160 corresponde a SQL Server 2022.

```sql
-- [Paso 10] Reactivar y verificar el procesamiento inteligente de consultas
USE AdventureWorks2025;
GO
ALTER DATABASE SCOPED CONFIGURATION SET PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = ON;
ALTER DATABASE SCOPED CONFIGURATION SET ROW_MODE_MEMORY_GRANT_FEEDBACK = ON;
ALTER DATABASE SCOPED CONFIGURATION SET BATCH_MODE_MEMORY_GRANT_FEEDBACK = ON;
ALTER DATABASE SCOPED CONFIGURATION SET BATCH_MODE_ON_ROWSTORE = ON;
GO
-- Verify database compatibility level (170 for SQL Server 2025)
SELECT
    name,
    compatibility_level,
    CASE compatibility_level
        WHEN 170 THEN 'SQL Server 2025'
        WHEN 160 THEN 'SQL Server 2022'
        WHEN 150 THEN 'SQL Server 2019'
        ELSE 'Older version'
    END AS version_name
FROM sys.databases
WHERE name = N'AdventureWorks2025';
GO
-- Verify Intelligent Query Processing features are enabled
SELECT
    name,
    value,
    value_for_secondary,
    is_value_default
FROM sys.database_scoped_configurations
WHERE name IN (
    N'BATCH_MODE_ADAPTIVE_JOINS',
    N'BATCH_MODE_MEMORY_GRANT_FEEDBACK',
    N'BATCH_MODE_ON_ROWSTORE',
    N'INTERLEAVED_EXECUTION_TVF',
    N'MEMORY_GRANT_FEEDBACK_PERCENTILE_GRANT',
    N'MEMORY_GRANT_FEEDBACK_PERSISTENCE',
    N'PARAMETER_SENSITIVE_PLAN_OPTIMIZATION',
    N'ROW_MODE_MEMORY_GRANT_FEEDBACK'
)
ORDER BY name;
GO
```

**Resultado esperado**

```text
name                compatibility_level  version_name
AdventureWorks2025  170                  SQL Server 2025

name                                    value  value_for_secondary  is_value_default
BATCH_MODE_ADAPTIVE_JOINS               1      NULL                 1
BATCH_MODE_MEMORY_GRANT_FEEDBACK        1      NULL                 1
BATCH_MODE_ON_ROWSTORE                  1      NULL                 1
INTERLEAVED_EXECUTION_TVF               1      NULL                 1
MEMORY_GRANT_FEEDBACK_PERCENTILE_GRANT  1      NULL                 1
MEMORY_GRANT_FEEDBACK_PERSISTENCE       1      NULL                 1
PARAMETER_SENSITIVE_PLAN_OPTIMIZATION   1      NULL                 1
ROW_MODE_MEMORY_GRANT_FEEDBACK          1      NULL                 1
```

**Verificación.** Si alguna característica muestra `value = 0`, habilítela con `ALTER DATABASE SCOPED CONFIGURATION SET <característica> = ON;`.

### 11. Demostrar la optimización Parameter Sensitive Plan (PSP)

1. Cree un procedimiento sin *hints* y ejecútelo con valores de distinta cardinalidad.

> **Qué hace:** crea `Lab06.GetOrdersByProduct_PSP`, idéntico al procedimiento original, y lo ejecuta alternando productos con pocas, bastantes y muchas filas.
>
> **Qué leer en el resultado:** en **Messages**, las lecturas de 897 deben ser bajas **aunque** se ejecute después de 870, y las de 870 no deben llegar al millón.
>
> **Por qué:** con PSP, la consulta compila un plan **dispatcher** que, en cada ejecución, mira el valor del parámetro, lo ubica en un rango de cardinalidad (bajo, medio o alto) según el histograma y envía la ejecución a una **variante** de la consulta con su propio plan. PSP solo actúa en predicados de igualdad sobre columnas con distribución muy sesgada, como `ProductID` en esta tabla.

```sql
-- [Paso 11] Crear el procedimiento sin hints y ejecutarlo con distintos productos
USE AdventureWorks2025;
GO
CREATE OR ALTER PROCEDURE Lab06.GetOrdersByProduct_PSP
    @ProductID INT
AS
BEGIN
    SET NOCOUNT ON;

    -- No query hints: let PSP handle it
    SELECT OrderLineID, SalesOrderID, CustomerID, OrderDate, LineTotal, Status
    FROM Lab06.OrderLines
    WHERE ProductID = @ProductID
    ORDER BY OrderDate DESC;
END;
GO
-- Clear cache to start fresh
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
-- Execute multiple times with different parameters
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 897;  -- Small dataset
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 707;  -- Medium dataset
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 870;  -- Large dataset
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 897;  -- Small dataset again
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 870;  -- Large dataset again
GO
```

**Resultado esperado**

```text
897: logical reads 60-100        (Index Seek + Key Lookup)
707: logical reads 30000-40000   (Clustered Index Scan)
870: logical reads 30000-40000   (Clustered Index Scan)
897: logical reads 60-100
870: logical reads 30000-40000
```

2. Analice en Query Store las variantes creadas por PSP.

> **Qué hace:** relaciona la consulta padre con sus variantes mediante `sys.query_store_query_variant` y muestra, por variante, el plan, el tipo de acceso, las ejecuciones y las lecturas.
>
> **Qué leer en el resultado:**
> - Una fila por variante: `query_variant_query_id` distinto, mismo `parent_query_id` y mismo `dispatcher_plan_id`.
> - `variant_text`: termina en `option (PLAN PER VALUE(ObjectID = …, QueryVariantID = n, predicate_range([…].[ProductID] = @ProductID, 100.0, 1000000.0)))`. Los dos números son los **límites** de los rangos de cardinalidad.
> - `access_pattern` y `avg_logical_reads` distintos por variante.
>
> **Por qué:**
> - **`INNER JOIN` con `sys.query_store_query_variant`**: es la vista que conecta la consulta padre (dispatcher) con cada variante. El laboratorio original consultaba `sys.query_store_plan_feedback`, que no tiene esa información.
> - **`INNER JOIN` con `query_store_query_text`**: el texto de la variante incluye la cláusula `PLAN PER VALUE`, que no aparece en el código del procedimiento.
> - **`CROSS APPLY` con `CASE`**: clasifica el tipo de acceso de cada plan para poder agrupar.

```sql
-- [Paso 11] Analizar las variantes PSP en Query Store
USE AdventureWorks2025;
GO
SELECT
    qv.parent_query_id,
    qv.dispatcher_plan_id,
    qv.query_variant_query_id,
    p.plan_id,
    ap.access_pattern,
    SUM(rs.count_executions) AS executions,
    SUM(rs.avg_logical_io_reads * rs.count_executions) / SUM(rs.count_executions) AS avg_logical_reads,
    MAX(rs.max_rowcount) AS max_rows,
    CAST(RIGHT(qt.query_sql_text, 220) AS NVARCHAR(220)) AS variant_text
FROM sys.query_store_query_variant AS qv
INNER JOIN sys.query_store_query AS parent
    ON parent.query_id = qv.parent_query_id
INNER JOIN sys.query_store_query AS q
    ON q.query_id = qv.query_variant_query_id
INNER JOIN sys.query_store_query_text AS qt
    ON qt.query_text_id = q.query_text_id
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
INNER JOIN sys.query_store_runtime_stats AS rs
    ON rs.plan_id = p.plan_id
CROSS APPLY (SELECT CASE
                 WHEN p.query_plan LIKE N'%Lookup="1"%' THEN 'Seek + Key Lookup'
                 WHEN p.query_plan LIKE N'%Clustered Index Scan%' THEN 'Clustered Index Scan'
                 ELSE 'Otro'
             END AS access_pattern) AS ap
WHERE parent.object_id = OBJECT_ID(N'Lab06.GetOrdersByProduct_PSP')
GROUP BY qv.parent_query_id, qv.dispatcher_plan_id, qv.query_variant_query_id,
         p.plan_id, ap.access_pattern, CAST(RIGHT(qt.query_sql_text, 220) AS NVARCHAR(220))
ORDER BY qv.query_variant_query_id;
GO
```

**Resultado esperado**

```text
parent_query_id  dispatcher_plan_id  query_variant_query_id  plan_id  access_pattern        executions  avg_logical_reads  max_rows
10               12                  11                      13       Seek + Key Lookup     2           60-100             20
10               12                  14                      15       Clustered Index Scan  3           30000-40000        328160
```

Con los límites predeterminados (100 y 1 000 000 filas), 897 cae en el rango bajo y 707 y 870 comparten el rango medio. Por eso se espera **al menos dos** variantes. Los identificadores serán distintos en su equipo.

**Verificación.** Haga clic en el plan real de una ejecución de 897 y en otro de 870. En las propiedades del operador **SELECT** compruebe que cada uno tiene un **QueryVariantID** distinto. En el XML del plan aparece el elemento `Dispatcher` con `ParameterSensitivePredicate`.

### 12. Forzar un plan con Query Store para estabilizar el rendimiento

1. Genere dos planes candidatos para la misma consulta.

> **Qué hace:** crea `Lab06.GetOrdersByProduct_Stable`, que excluye la consulta de PSP con `USE HINT`, y provoca los dos planes posibles:
> - Compila con 897 (*Seek + Key Lookup*) y lo reutiliza con 870.
> - Vacía la caché, compila con 870 (*Scan*) y lo reutiliza con 897.
>
> **Qué leer en el resultado:** en **Messages**, las cuatro cifras de `logical reads`: el peor caso de cada plan.
>
> **Por qué:**
> - Forzar un plan solo tiene sentido si Query Store ya tiene **varios planes** de la misma consulta para comparar.
> - Se usa una consulta sin PSP porque PSP reparte las ejecuciones entre variantes y el forzado debe hacerse sobre cada variante. Con una consulta "normal", el efecto del forzado se ve con claridad.

```sql
-- [Paso 12] Generar dos planes candidatos para la misma consulta
USE AdventureWorks2025;
GO
CREATE OR ALTER PROCEDURE Lab06.GetOrdersByProduct_Stable
    @ProductID INT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT OrderLineID, SalesOrderID, CustomerID, OrderDate, LineTotal, Status
    FROM Lab06.OrderLines
    WHERE ProductID = @ProductID
    ORDER BY OrderDate DESC
    OPTION (USE HINT ('DISABLE_PARAMETER_SENSITIVE_PLAN_OPTIMIZATION'));
END;
GO
-- Plan A: compiled for a small product (Seek + Key Lookup), then reused for 870
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
EXEC Lab06.GetOrdersByProduct_Stable @ProductID = 897;
EXEC Lab06.GetOrdersByProduct_Stable @ProductID = 870;
GO
-- Plan B: compiled for the large product (Clustered Index Scan), then reused for 897
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
EXEC Lab06.GetOrdersByProduct_Stable @ProductID = 870;
EXEC Lab06.GetOrdersByProduct_Stable @ProductID = 897;
GO
```

**Resultado esperado**

```text
Plan A, 897: logical reads 60-100
Plan A, 870: logical reads 1000000-1400000   <- peor caso del plan A
Plan B, 870: logical reads 30000-40000
Plan B, 897: logical reads 30000-40000       <- peor caso del plan B
```

2. Compare los planes y fuerce el de mejor peor caso.

> **Qué hace:** muestra los planes de la consulta con su mínimo y su máximo de lecturas, y fuerza el plan cuyo **máximo** es menor.
>
> **Qué leer en el resultado:** dos planes; el *Scan* tiene un `max_logical_reads` ≈ 30 veces menor. `forced_plan_id` es el del *Scan*.
>
> **Por qué:** el laboratorio original fuerza el plan con **menor promedio**, criterio que aquí elegiría el plan *Seek* si se ejecutara sobre todo con productos pequeños, y ese plan cuesta más de un millón de lecturas cuando llega el 870. Para **estabilizar**, conviene minimizar el peor caso: el *Scan* nunca es desastroso.

```sql
-- [Paso 12] Comparar los planes en Query Store y forzar el de mejor peor caso
USE AdventureWorks2025;
GO
-- Candidate plans for the same query
SELECT
    q.query_id,
    p.plan_id,
    ap.access_pattern,
    SUM(rs.count_executions) AS executions,
    MIN(rs.min_logical_io_reads) AS min_logical_reads,
    MAX(rs.max_logical_io_reads) AS max_logical_reads,
    MAX(rs.max_duration) / 1000.0 AS max_duration_ms
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
INNER JOIN sys.query_store_runtime_stats AS rs
    ON rs.plan_id = p.plan_id
CROSS APPLY (SELECT CASE
                 WHEN p.query_plan LIKE N'%Lookup="1"%' THEN 'Seek + Key Lookup'
                 WHEN p.query_plan LIKE N'%Clustered Index Scan%' THEN 'Clustered Index Scan'
                 ELSE 'Otro'
             END AS access_pattern) AS ap
WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersByProduct_Stable')
GROUP BY q.query_id, p.plan_id, ap.access_pattern
ORDER BY max_logical_reads;
GO
-- Force the plan with the lowest worst case
DECLARE @query_id BIGINT, @plan_id BIGINT;

SELECT TOP (1)
       @query_id = q.query_id,
       @plan_id  = p.plan_id
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
INNER JOIN sys.query_store_runtime_stats AS rs
    ON rs.plan_id = p.plan_id
WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersByProduct_Stable')
GROUP BY q.query_id, p.plan_id
ORDER BY MAX(rs.max_logical_io_reads) ASC;

EXEC sys.sp_query_store_force_plan @query_id = @query_id, @plan_id = @plan_id;

SELECT @query_id AS forced_query_id, @plan_id AS forced_plan_id;
GO
```

**Resultado esperado**

```text
query_id  plan_id  access_pattern        executions  min_logical_reads  max_logical_reads
20        22       Clustered Index Scan  2           30000-40000        30000-40000
20        21       Seek + Key Lookup     2           60-100             1000000-1400000

forced_query_id  forced_plan_id
20               22
```

3. Verifique que el plan forzado se usa con cualquier valor.

> **Qué hace:** confirma el forzado en `sys.query_store_plan`, vacía la caché y ejecuta el procedimiento con dos productos pequeños.
>
> **Qué leer en el resultado:** `is_forced_plan` = 1, `force_failure_count` = 0 y, en **Messages**, ≈ 30 000-40 000 lecturas también para 897 y 707: se usa el *Scan* forzado aunque la compilación con esos valores habría elegido otro plan.
>
> **Por qué:** `plan_forcing_type_desc` distingue el forzado manual (`MANUAL`) del automático (`AUTO`, *automatic plan correction*). `last_force_failure_reason_desc` explica por qué un forzado falla, por ejemplo si se elimina un índice que usa el plan.

```sql
-- [Paso 12] Verificar el plan forzado
USE AdventureWorks2025;
GO
SELECT
    q.query_id,
    p.plan_id,
    p.is_forced_plan,
    p.plan_forcing_type_desc,
    p.force_failure_count,
    p.last_force_failure_reason_desc,
    OBJECT_NAME(q.object_id) AS procedure_name
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersByProduct_Stable')
  AND p.is_forced_plan = 1;
GO
-- Test that the forced plan is used, even for small products
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
EXEC Lab06.GetOrdersByProduct_Stable @ProductID = 897;
EXEC Lab06.GetOrdersByProduct_Stable @ProductID = 707;
GO
```

**Resultado esperado**

```text
query_id  plan_id  is_forced_plan  plan_forcing_type_desc  force_failure_count  last_force_failure_reason_desc  procedure_name
20        22       1               MANUAL                  0                    NONE                            GetOrdersByProduct_Stable
```

**Verificación.** En el plan real de la ejecución con 897, abra las propiedades del operador **SELECT** y compruebe que **Use plan** = `True`. El plan es un **Clustered Index Scan**, aunque el valor sea pequeño. El plan queda forzado hasta el procedimiento 16.

### 13. Analizar el ajuste de las concesiones de memoria con Query Store

1. Repita el escenario de *spill* del procedimiento 9, ahora con *memory grant feedback* activo.

> **Qué hace:** vacía la caché, compila `GetOrdersSorted` con `20000` (concesión mínima) y lo ejecuta 4 veces con `1000`. Después de cada ejecución guarda en una variable de tabla la memoria concedida, la usada y los *spills* de esa ejecución.
>
> **Qué leer en el resultado:** la tabla final, una fila por ejecución:
> - Ejecución 1: `last_grant_kb` pequeño y `last_spills` > 0, como en el procedimiento 9.
> - Ejecuciones 2 a 4: `last_grant_kb` crece y `last_spills` baja a 0. **El plan es el mismo**; solo cambió la memoria.
>
> **Por qué:**
> - *Memory grant feedback* compara, al terminar cada ejecución, la memoria concedida con la necesaria y **corrige la concesión del plan en caché** para la siguiente. No recompila.
> - Con `MEMORY_GRANT_FEEDBACK_PERCENTILE_GRANT`, el ajuste se basa en el historial y puede necesitar 1-3 ejecuciones para estabilizarse.
> - La variable de tabla y el bucle `WHILE` permiten ver el valor `last_*` de cada ejecución. Las DMV solo guardan la última.

```sql
-- [Paso 13] Ejecutar varias veces para activar el memory grant feedback
USE AdventureWorks2025;
GO
-- Clear cache
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
-- Compile with a selective value: tiny memory grant
EXEC Lab06.GetOrdersSorted @MinLineTotal = 20000;
GO
-- Execute 4 times with a non-selective value and log each execution
DECLARE @log TABLE
(
    execution_no        INT,
    last_grant_kb       BIGINT,
    last_used_grant_kb  BIGINT,
    last_ideal_grant_kb BIGINT,
    last_spills         BIGINT,
    last_elapsed_ms     DECIMAL(12,1)
);
DECLARE @i INT = 1;

WHILE @i <= 4
BEGIN
    EXEC Lab06.GetOrdersSorted @MinLineTotal = 1000;

    INSERT INTO @log
    SELECT @i,
           qs.last_grant_kb,
           qs.last_used_grant_kb,
           qs.last_ideal_grant_kb,
           qs.last_spills,
           qs.last_elapsed_time / 1000.0
    FROM sys.dm_exec_query_stats AS qs
    CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
    WHERE st.objectid = OBJECT_ID(N'Lab06.GetOrdersSorted')
      AND st.dbid = DB_ID();

    SET @i += 1;
END;

SELECT * FROM @log ORDER BY execution_no;
GO
```

**Resultado esperado**

```text
execution_no  last_grant_kb       last_used_grant_kb  last_ideal_grant_kb  last_spills  last_elapsed_ms
1             1024-2048           1024-2048           cientos de miles     > 0          alto
2             cientos de miles    cientos de miles    cientos de miles     0            menor
3             cientos de miles    cientos de miles    cientos de miles     0            menor
4             cientos de miles    cientos de miles    cientos de miles     0            menor
```

**Verificación.** En el plan real de la **última** ejecución, abra las propiedades del **SELECT** y despliegue **MemoryGrantInfo**. **IsMemoryGrantFeedbackAdjusted** debe mostrar `Yes: Adjusting` o `Yes: Stable`, y el **Sort** ya no tiene advertencia de *spill*.

2. Analice el ajuste en Query Store.

> **Qué hace:** muestra, por plan e intervalo, la memoria máxima usada y el espacio de `tempdb` de `GetOrdersSorted`, y la información de *feedback* que Query Store conserva para sus planes.
>
> **Qué leer en el resultado:**
> - Los intervalos del procedimiento 9 tienen `max_tempdb_kb` > 0 (*spills*); los del final del procedimiento 13 bajan a 0.
> - `sys.query_store_plan_feedback`: una fila con `feature_desc` = `Memory Grant Feedback`. `feedback_data` contiene la concesión aprendida.
>
> **Por qué:**
> - Las columnas de memoria y de `tempdb` de `sys.query_store_runtime_stats` están en **páginas de 8 KB**; por eso se multiplican por 8.
> - **`INNER JOIN` con `sys.query_store_runtime_stats_interval`** añade el inicio de cada intervalo de 1 minuto.
> - `sys.query_store_plan_feedback` es la persistencia del *feedback*: si el plan sale de la caché, la próxima compilación parte de la concesión aprendida.

```sql
-- [Paso 13] Analizar el ajuste de memoria en Query Store
USE AdventureWorks2025;
GO
-- Memory usage and tempdb spills per plan and interval
SELECT
    q.query_id,
    p.plan_id,
    rsi.start_time AS interval_start,
    rs.count_executions,
    rs.avg_query_max_used_memory * 8 AS avg_used_memory_kb,
    rs.max_query_max_used_memory * 8 AS max_used_memory_kb,
    rs.avg_tempdb_space_used * 8 AS avg_tempdb_kb,
    rs.max_tempdb_space_used * 8 AS max_tempdb_kb,
    rs.avg_duration / 1000.0 AS avg_duration_ms
FROM sys.query_store_query AS q
INNER JOIN sys.query_store_plan AS p
    ON p.query_id = q.query_id
INNER JOIN sys.query_store_runtime_stats AS rs
    ON rs.plan_id = p.plan_id
INNER JOIN sys.query_store_runtime_stats_interval AS rsi
    ON rsi.runtime_stats_interval_id = rs.runtime_stats_interval_id
WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersSorted')
ORDER BY rsi.start_time, p.plan_id;
GO
-- Persisted memory grant feedback
SELECT
    pf.plan_feedback_id,
    pf.plan_id,
    pf.feature_desc,
    pf.feedback_data,
    pf.state_desc,
    pf.create_time,
    pf.last_updated_time
FROM sys.query_store_plan_feedback AS pf
WHERE pf.plan_id IN (
    SELECT p.plan_id
    FROM sys.query_store_plan AS p
    INNER JOIN sys.query_store_query AS q
        ON q.query_id = p.query_id
    WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersSorted')
);
GO
```

**Resultado esperado**

```text
query_id  plan_id  interval_start      count_executions  max_used_memory_kb  max_tempdb_kb  avg_duration_ms
30        31       (procedimiento 9)   2                 1024-2048           > 0            ...
30        32       (procedimiento 13)  5                 cientos de miles    > 0 (1.ª ejec.) ...
...

plan_feedback_id  plan_id  feature_desc           feedback_data                     state_desc
1                 32       Memory Grant Feedback  {"AdditionalMemoryKB":"…", …}     ...
```

El contenido exacto de `feedback_data` y de `state_desc` depende de la compilación de SQL Server 2025.

**Verificación.** Compruebe que el uso de `tempdb` desaparece en las últimas ejecuciones. Si ve varios intervalos para el mismo plan, observe cómo cambian `max_used_memory_kb` y `max_tempdb_kb` entre ellos.

### 14. Crear una guía de plan para aplicar hints sin modificar el código de la aplicación

1. Cree una guía de plan.

> **Qué hace:**
> 1. Extrae de la definición de `Lab06.GetOrdersByProduct_PSP` el texto **exacto** de su `SELECT`.
> 2. Crea con ese texto una guía de plan de tipo `OBJECT` que añade `OPTIMIZE FOR (@ProductID UNKNOWN)`.
> 3. Ejecuta el procedimiento con 870 y 897 y comprueba en el plan en caché que se aplicó la guía.
>
> **Qué leer en el resultado:**
> - `statement_for_plan_guide`: el texto de la sentencia usado en la guía.
> - `is_disabled` = 0 y `scope_type_desc` = `OBJECT`.
> - `plan_guide_name` = `PG_OrdersByProduct_OptimizeUnknown` y `estimated_rows` ≈ 5 600.
>
> **Por qué:**
> - Una guía de plan aplica *hints* a código que no se puede modificar (aplicaciones de terceros).
> - `@stmt` debe coincidir **carácter por carácter** con la sentencia del módulo; si no coincide, `sp_create_plan_guide` falla. Extraerlo con `OBJECT_DEFINITION` evita errores al copiar y pegar. El laboratorio original, además, no cerraba la comilla de `@hints`.
> - Una consulta con `OPTIMIZE FOR` no es elegible para PSP: la guía sustituye las variantes por un único plan "promedio".
> - Crear la guía invalida automáticamente el plan en caché del procedimiento.

```sql
-- [Paso 14] Crear una guía de plan con OPTIMIZE FOR UNKNOWN
USE AdventureWorks2025;
GO
-- Extract the exact statement text from the procedure definition
DECLARE @def   NVARCHAR(MAX) = OBJECT_DEFINITION(OBJECT_ID(N'Lab06.GetOrdersByProduct_PSP'));
DECLARE @start INT = CHARINDEX(N'SELECT', @def);
DECLARE @stmt  NVARCHAR(MAX) = SUBSTRING(@def, @start, CHARINDEX(N';', @def, @start) - @start);

SELECT @stmt AS statement_for_plan_guide;

IF EXISTS (SELECT 1 FROM sys.plan_guides WHERE name = N'PG_OrdersByProduct_OptimizeUnknown')
    EXEC sys.sp_control_plan_guide @operation = N'DROP', @name = N'PG_OrdersByProduct_OptimizeUnknown';

-- Create a plan guide with OPTIMIZE FOR UNKNOWN
EXEC sys.sp_create_plan_guide
    @name = N'PG_OrdersByProduct_OptimizeUnknown',
    @stmt = @stmt,
    @type = N'OBJECT',
    @module_or_batch = N'Lab06.GetOrdersByProduct_PSP',
    @params = NULL,
    @hints = N'OPTION (OPTIMIZE FOR (@ProductID UNKNOWN))';
GO
-- Verify plan guide creation
SELECT plan_guide_id, name, create_date, is_disabled, scope_type_desc, hints
FROM sys.plan_guides
WHERE name = N'PG_OrdersByProduct_OptimizeUnknown';
GO
-- Test with plan guide active
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 870;
GO
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 897;
GO
-- Verify plan guide was used
SELECT
    qs.execution_count,
    qs.total_logical_reads / qs.execution_count AS avg_logical_reads,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:StmtSimple/@PlanGuideName)[1]', 'sysname') AS plan_guide_name,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:StmtSimple/@StatementEstRows)[1]', 'float') AS estimated_rows,
    qp.query_plan
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) AS qp
WHERE st.objectid = OBJECT_ID(N'Lab06.GetOrdersByProduct_PSP')
  AND st.dbid = DB_ID();
GO
-- Clean up plan guide
EXEC sys.sp_control_plan_guide @operation = N'DROP', @name = N'PG_OrdersByProduct_OptimizeUnknown';
GO
```

**Resultado esperado**

```text
plan_guide_id  name                                create_date          is_disabled  scope_type_desc  hints
65536          PG_OrdersByProduct_OptimizeUnknown  2026-xx-xx xx:xx:xx  0            OBJECT           OPTION (OPTIMIZE FOR (@ProductID UNKNOWN))

execution_count  avg_logical_reads   plan_guide_name                     estimated_rows
2                (según el plan)     PG_OrdersByProduct_OptimizeUnknown  5600 aprox.
```

Las dos ejecuciones usan **un solo plan**, como en `_OptimizeUnknown` del procedimiento 8, aunque el código del procedimiento no tiene ningún *hint*.

**Verificación.** En las propiedades del operador **SELECT** del plan real, compruebe que **PlanGuideName** = `PG_OrdersByProduct_OptimizeUnknown` y **PlanGuideDB** = `AdventureWorks2025`.

2. Aplique el mismo ajuste con **Query Store hints**, la alternativa moderna a las guías de plan.

> **Qué hace:** localiza la consulta padre de `GetOrdersByProduct_PSP` en Query Store, le asigna el *hint* `DISABLE_PARAMETER_SNIFFING` (equivalente a `OPTIMIZE FOR UNKNOWN`), lo prueba y lo retira.
>
> **Qué leer en el resultado:**
> - `sys.query_store_query_hints`: `query_hint_text` con el *hint* y `query_hint_failure_count` = 0.
> - `query_store_hint_text` en el plan en caché: el *hint* aplicado.
>
> **Por qué:**
> - Los Query Store hints se asocian al `query_id`, no al texto. No hay que reproducir la sentencia carácter por carácter, sobreviven a reinicios y se gestionan con dos procedimientos: `sp_query_store_set_hints` y `sp_query_store_clear_hints`.
> - El filtro `NOT IN (… query_variant_query_id …)` descarta las variantes PSP y deja la consulta padre, que es la que corresponde al texto del procedimiento.

```sql
-- [Paso 14] Alternativa moderna: Query Store hints
USE AdventureWorks2025;
GO
DECLARE @query_id BIGINT;

SELECT TOP (1) @query_id = q.query_id
FROM sys.query_store_query AS q
WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersByProduct_PSP')
  AND q.query_id NOT IN (SELECT query_variant_query_id FROM sys.query_store_query_variant)
ORDER BY q.query_id;

EXEC sys.sp_query_store_set_hints
    @query_id = @query_id,
    @query_hints = N'OPTION (USE HINT (''DISABLE_PARAMETER_SNIFFING''))';

SELECT query_hint_id, query_id, query_hint_text, query_hint_failure_count,
       last_query_hint_failure_reason_desc, source_desc
FROM sys.query_store_query_hints
WHERE query_id = @query_id;
GO
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 870;
EXEC Lab06.GetOrdersByProduct_PSP @ProductID = 897;
GO
-- The cached plan shows the Query Store hint
SELECT
    qs.execution_count,
    qs.total_logical_reads / qs.execution_count AS avg_logical_reads,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:StmtSimple/@QueryStoreStatementHintText)[1]', 'nvarchar(400)') AS query_store_hint_text,
    qp.query_plan.value('declare namespace p="http://schemas.microsoft.com/sqlserver/2004/07/showplan";
        (//p:StmtSimple/@StatementEstRows)[1]', 'float') AS estimated_rows,
    qp.query_plan
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
CROSS APPLY sys.dm_exec_query_plan(qs.plan_handle) AS qp
WHERE st.objectid = OBJECT_ID(N'Lab06.GetOrdersByProduct_PSP')
  AND st.dbid = DB_ID();
GO
-- Remove the Query Store hint
DECLARE @query_id BIGINT;

SELECT TOP (1) @query_id = h.query_id
FROM sys.query_store_query_hints AS h
INNER JOIN sys.query_store_query AS q
    ON q.query_id = h.query_id
WHERE q.object_id = OBJECT_ID(N'Lab06.GetOrdersByProduct_PSP');

IF @query_id IS NOT NULL
    EXEC sys.sp_query_store_clear_hints @query_id = @query_id;
GO
```

**Resultado esperado**

```text
query_hint_id  query_id  query_hint_text                                       query_hint_failure_count  last_query_hint_failure_reason_desc  source_desc
1              40        OPTION (USE HINT ('DISABLE_PARAMETER_SNIFFING'))      0                         NONE                                 User

execution_count  avg_logical_reads  query_store_hint_text                              estimated_rows
2                (según el plan)    OPTION (USE HINT ('DISABLE_PARAMETER_SNIFFING'))   5600 aprox.
```

**Verificación.** En las propiedades del operador **SELECT** del plan real aparecen **QueryStoreStatementHintId** y **QueryStoreStatementHintText**. Tras el último bloque, `SELECT * FROM sys.query_store_query_hints;` no devuelve filas.

### 15. Generar un informe integral de comparación de rendimiento

> **Qué hace:** genera, a partir de Query Store, dos informes de todas las consultas de los procedimientos `Lab06`:
> 1. **Detalle por plan:** procedimiento, consulta, plan, si es variante PSP o está forzado, tipo de acceso, ejecuciones, lecturas medias y máximas, CPU, duración, memoria y `tempdb`.
> 2. **Resumen por procedimiento:** número de planes, ejecuciones, lecturas medias y peor caso.
>
> **Qué leer en el resultado:** compare cada técnica con el procedimiento original:
> - `GetOrdersByProduct` con su peor caso de más de un millón de lecturas.
> - `RECOMPILE`, `OPTIMIZE FOR`, PSP y plan forzado con peores casos de decenas de miles.
> - Los procedimientos con `max_tempdb_kb` > 0 sufrieron *spills*.
>
> **Por qué:**
> - **`LEFT JOIN` con `sys.query_store_query_variant`**: una consulta normal no tiene fila en esa vista. `LEFT JOIN` la conserva y marca `is_psp_variant = 0`. Con `INNER JOIN` solo aparecerían las variantes.
> - **`LEFT JOIN` a la consulta padre**: para una variante, el procedimiento se toma de su consulta padre (`COALESCE`), por si la variante no tiene `object_id`.
> - Las medias se ponderan por `count_executions` porque cada fila de `runtime_stats` resume un intervalo con distinto número de ejecuciones.
> - La CTE calcula el detalle una sola vez y el resumen se agrega sobre ella.

```sql
-- [Paso 15] Informe integral de comparación de rendimiento desde Query Store
USE AdventureWorks2025;
GO
-- Detail per plan
WITH plan_stats AS
(
    SELECT
        OBJECT_NAME(COALESCE(NULLIF(q.object_id, 0), parent.object_id)) AS procedure_name,
        q.query_id,
        p.plan_id,
        CASE WHEN qv.query_variant_query_id IS NULL THEN 0 ELSE 1 END AS is_psp_variant,
        p.is_forced_plan,
        ap.access_pattern,
        SUM(rs.count_executions) AS executions,
        SUM(rs.avg_logical_io_reads * rs.count_executions) / SUM(rs.count_executions) AS avg_logical_reads,
        MAX(rs.max_logical_io_reads) AS max_logical_reads,
        SUM(rs.avg_cpu_time * rs.count_executions) / SUM(rs.count_executions) / 1000.0 AS avg_cpu_ms,
        SUM(rs.avg_duration * rs.count_executions) / SUM(rs.count_executions) / 1000.0 AS avg_duration_ms,
        MAX(rs.max_query_max_used_memory) * 8 AS max_used_memory_kb,
        MAX(rs.max_tempdb_space_used) * 8 AS max_tempdb_kb
    FROM sys.query_store_query AS q
    INNER JOIN sys.query_store_plan AS p
        ON p.query_id = q.query_id
    INNER JOIN sys.query_store_runtime_stats AS rs
        ON rs.plan_id = p.plan_id
    LEFT JOIN sys.query_store_query_variant AS qv
        ON qv.query_variant_query_id = q.query_id
    LEFT JOIN sys.query_store_query AS parent
        ON parent.query_id = qv.parent_query_id
    CROSS APPLY (SELECT CASE
                     WHEN p.query_plan LIKE N'%Lookup="1"%' THEN 'Seek + Key Lookup'
                     WHEN p.query_plan LIKE N'%Clustered Index Scan%' THEN 'Clustered Index Scan'
                     WHEN p.query_plan LIKE N'%Dispatcher%' THEN 'PSP Dispatcher'
                     ELSE 'Otro'
                 END AS access_pattern) AS ap
    WHERE OBJECT_SCHEMA_NAME(COALESCE(NULLIF(q.object_id, 0), parent.object_id)) = N'Lab06'
    GROUP BY COALESCE(NULLIF(q.object_id, 0), parent.object_id),
             q.query_id, p.plan_id, qv.query_variant_query_id, p.is_forced_plan, ap.access_pattern
)
SELECT *
FROM plan_stats
ORDER BY procedure_name, query_id, plan_id;
GO
-- Summary per procedure
WITH plan_stats AS
(
    SELECT
        OBJECT_NAME(COALESCE(NULLIF(q.object_id, 0), parent.object_id)) AS procedure_name,
        p.plan_id,
        rs.count_executions,
        rs.avg_logical_io_reads,
        rs.max_logical_io_reads,
        rs.max_tempdb_space_used
    FROM sys.query_store_query AS q
    INNER JOIN sys.query_store_plan AS p
        ON p.query_id = q.query_id
    INNER JOIN sys.query_store_runtime_stats AS rs
        ON rs.plan_id = p.plan_id
    LEFT JOIN sys.query_store_query_variant AS qv
        ON qv.query_variant_query_id = q.query_id
    LEFT JOIN sys.query_store_query AS parent
        ON parent.query_id = qv.parent_query_id
    WHERE OBJECT_SCHEMA_NAME(COALESCE(NULLIF(q.object_id, 0), parent.object_id)) = N'Lab06'
)
SELECT
    procedure_name,
    COUNT(DISTINCT plan_id) AS plans,
    SUM(count_executions) AS executions,
    CAST(SUM(avg_logical_io_reads * count_executions) / SUM(count_executions) AS DECIMAL(18,0)) AS avg_logical_reads,
    MAX(max_logical_io_reads) AS worst_logical_reads,
    MAX(max_tempdb_space_used) * 8 AS worst_tempdb_kb
FROM plan_stats
GROUP BY procedure_name
ORDER BY worst_logical_reads DESC;
GO
```

**Resultado esperado** (resumen por procedimiento; las cifras son orientativas)

```text
procedure_name                      plans  executions  avg_logical_reads  worst_logical_reads  worst_tempdb_kb
GetOrdersByProduct                  3      4           ~ 350000           1000000-1400000      > 0
GetOrdersByProduct_Stable           2      6           ~ 250000           1000000-1400000      > 0
GetOrdersSorted                     2-3    8-9         30000-40000        30000-40000          > 0
GetOrdersByProduct_PSP              3-5    9           ~ 20000            30000-40000          0
GetOrdersByProduct_OptimizeFor      1      2           30000-40000        30000-40000          0
GetOrdersByProduct_OptimizeUnknown  1      2           (según el plan)    (según el plan)      (según el plan)
```

`GetOrdersByProduct_Stable` conserva en su historial el peor caso **anterior** al forzado; las ejecuciones posteriores al forzado tienen el costo del *Scan*.

Con los resultados, complete esta tabla de conclusiones:

| Técnica | Peor caso (lecturas) | Costo adicional | Cuándo usarla |
| --- | --- | --- | --- |
| Sin tratamiento (plan compilado con 897) | > 1 millón y *spill* | — | Nunca con datos tan sesgados. |
| `OPTION (RECOMPILE)` | ≈ recorrido completo | Compilación en **cada** ejecución | Consultas poco frecuentes y costosas. |
| `OPTIMIZE FOR (valor)` | ≈ recorrido completo | Valores pequeños pagan el *Scan* | Hay un valor dominante conocido y estable. |
| `OPTIMIZE FOR UNKNOWN` | Depende de la densidad | Un plan "promedio" para todos | Distribución uniforme; rara vez con sesgo. |
| PSP (SQL Server 2022/2025) | ≈ recorrido completo | Ninguno en el código | Predicados de igualdad con sesgo; primera opción. |
| Plan forzado en Query Store | ≈ recorrido completo | Hay que revisar si el plan sigue siendo válido | Estabilizar rápido sin tocar el código. |
| Guía de plan / Query Store hints | Según el *hint* | Mantenimiento fuera del código | Aplicaciones de terceros; preferir Query Store hints. |
| *Memory grant feedback* | Elimina *spills* tras 1-3 ejecuciones | Primeras ejecuciones con *spill* | Activo por defecto en compatibilidad 150 o superior. |

**Verificación.** Confirme que el informe incluye todos los procedimientos `Lab06` y que `GetOrdersByProduct_PSP` aparece con varias filas en el detalle (`is_psp_variant` = 1).

### 16. Limpiar el entorno del laboratorio

> **Qué hace:**
> 1. Desfuerza los planes y retira los Query Store hints de las consultas de `Lab06`.
> 2. Elimina las guías de plan del laboratorio.
> 3. Elimina los procedimientos, la tabla y el esquema `Lab06`.
> 4. Restablece las configuraciones con ámbito de base de datos a su valor predeterminado (`ON`).
> 5. Verifica que no quedan objetos ni configuraciones del laboratorio.
>
> **Qué leer en el resultado:** todos los contadores en 0 y las cuatro configuraciones con `value = 1`.
>
> **Por qué:**
> - Las guías de plan se eliminan **antes** que los procedimientos: SQL Server no permite eliminar un módulo al que hace referencia una guía de plan.
> - Los cursores recorren los planes forzados y los *hints* porque `sp_query_store_unforce_plan` y `sp_query_store_clear_hints` actúan sobre una consulta cada vez.
> - El nivel de compatibilidad y Query Store se dejan como estaban si anotó sus valores en el procedimiento 1. Si eran distintos de 170 y `ON`, use las sentencias comentadas al final.

```sql
-- [Paso 16] Limpiar el entorno del laboratorio
USE AdventureWorks2025;
GO
-- 1. Unforce plans of Lab06 queries
DECLARE @query_id BIGINT, @plan_id BIGINT;
DECLARE forced_plans CURSOR LOCAL FAST_FORWARD FOR
    SELECT p.query_id, p.plan_id
    FROM sys.query_store_plan AS p
    INNER JOIN sys.query_store_query AS q
        ON q.query_id = p.query_id
    WHERE p.is_forced_plan = 1
      AND OBJECT_SCHEMA_NAME(q.object_id) = N'Lab06';
OPEN forced_plans;
FETCH NEXT FROM forced_plans INTO @query_id, @plan_id;
WHILE @@FETCH_STATUS = 0
BEGIN
    EXEC sys.sp_query_store_unforce_plan @query_id = @query_id, @plan_id = @plan_id;
    FETCH NEXT FROM forced_plans INTO @query_id, @plan_id;
END;
CLOSE forced_plans;
DEALLOCATE forced_plans;
GO
-- 2. Clear Query Store hints of Lab06 queries
DECLARE @query_id BIGINT;
DECLARE hinted_queries CURSOR LOCAL FAST_FORWARD FOR
    SELECT h.query_id
    FROM sys.query_store_query_hints AS h
    INNER JOIN sys.query_store_query AS q
        ON q.query_id = h.query_id
    WHERE OBJECT_SCHEMA_NAME(q.object_id) = N'Lab06';
OPEN hinted_queries;
FETCH NEXT FROM hinted_queries INTO @query_id;
WHILE @@FETCH_STATUS = 0
BEGIN
    EXEC sys.sp_query_store_clear_hints @query_id = @query_id;
    FETCH NEXT FROM hinted_queries INTO @query_id;
END;
CLOSE hinted_queries;
DEALLOCATE hinted_queries;
GO
-- 3. Drop lab plan guides (before dropping the procedures)
IF EXISTS (SELECT 1 FROM sys.plan_guides WHERE name = N'PG_OrdersByProduct_OptimizeUnknown')
    EXEC sys.sp_control_plan_guide @operation = N'DROP', @name = N'PG_OrdersByProduct_OptimizeUnknown';
GO
-- 4. Drop lab objects
DROP PROCEDURE IF EXISTS Lab06.GetOrdersByProduct;
DROP PROCEDURE IF EXISTS Lab06.GetOrdersByProduct_OptimizeFor;
DROP PROCEDURE IF EXISTS Lab06.GetOrdersByProduct_OptimizeUnknown;
DROP PROCEDURE IF EXISTS Lab06.GetOrdersByProduct_PSP;
DROP PROCEDURE IF EXISTS Lab06.GetOrdersByProduct_Stable;
DROP PROCEDURE IF EXISTS Lab06.GetOrdersSorted;
DROP TABLE IF EXISTS Lab06.OrderLines;
GO
DROP SCHEMA IF EXISTS Lab06;
GO
-- 5. Restore database scoped configurations to their defaults
ALTER DATABASE SCOPED CONFIGURATION SET PARAMETER_SENSITIVE_PLAN_OPTIMIZATION = ON;
ALTER DATABASE SCOPED CONFIGURATION SET ROW_MODE_MEMORY_GRANT_FEEDBACK = ON;
ALTER DATABASE SCOPED CONFIGURATION SET BATCH_MODE_MEMORY_GRANT_FEEDBACK = ON;
ALTER DATABASE SCOPED CONFIGURATION SET BATCH_MODE_ON_ROWSTORE = ON;
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO
-- 6. Restore the original values noted in step 1 (only if they were different)
-- ALTER DATABASE AdventureWorks2025 SET COMPATIBILITY_LEVEL = 160;
-- ALTER DATABASE AdventureWorks2025 SET QUERY_STORE CLEAR;
-- ALTER DATABASE AdventureWorks2025 SET QUERY_STORE = OFF;
GO
-- 7. Verify
SELECT
    (SELECT COUNT(*) FROM sys.schemas WHERE name = N'Lab06') AS lab_schema,
    (SELECT COUNT(*) FROM sys.objects WHERE SCHEMA_NAME(schema_id) = N'Lab06') AS lab_objects,
    (SELECT COUNT(*) FROM sys.plan_guides WHERE name LIKE N'PG_OrdersByProduct%') AS lab_plan_guides,
    (SELECT COUNT(*) FROM sys.query_store_plan WHERE is_forced_plan = 1) AS forced_plans,
    (SELECT COUNT(*) FROM sys.query_store_query_hints) AS query_store_hints;

SELECT name, value, is_value_default
FROM sys.database_scoped_configurations
WHERE name IN (N'PARAMETER_SENSITIVE_PLAN_OPTIMIZATION',
               N'ROW_MODE_MEMORY_GRANT_FEEDBACK',
               N'BATCH_MODE_MEMORY_GRANT_FEEDBACK',
               N'BATCH_MODE_ON_ROWSTORE')
ORDER BY name;
GO
```

**Resultado esperado**

```text
lab_schema  lab_objects  lab_plan_guides  forced_plans  query_store_hints
0           0            0                0             0

name                                   value  is_value_default
BATCH_MODE_MEMORY_GRANT_FEEDBACK       1      1
BATCH_MODE_ON_ROWSTORE                 1      1
PARAMETER_SENSITIVE_PLAN_OPTIMIZATION  1      1
ROW_MODE_MEMORY_GRANT_FEEDBACK         1      1
```

**Verificación.** En **Object Explorer**, actualice `AdventureWorks2025` y confirme que el esquema `Lab06` ya no existe. Si quiere dejar la base exactamente como antes del laboratorio, restaure el respaldo.

## Conclusiones del laboratorio

- El *parameter sniffing* **no es un error**: compilar con el valor real suele dar buenos planes. Se vuelve un problema cuando la distribución de los datos está muy sesgada y el plan ideal **cambia** según el valor (aquí, *Seek + Key Lookup* frente a *Scan*).
- Un índice cubriente reduce el problema porque un *Seek* sirve para todos los valores. Antes de usar *hints*, revise si un índice mejor elimina la sensibilidad al parámetro.
- El mismo plan reutilizado arrastra también su **concesión de memoria**: subestimar provoca *spills* a `tempdb`; sobrestimar desperdicia memoria y provoca esperas `RESOURCE_SEMAPHORE`.
- Diagnóstico:
  1. Compare **Estimated** con **Actual Number of Rows** en el plan real.
  2. Compare `ParameterCompiledValue` con `ParameterRuntimeValue`.
  3. Use `sys.dm_exec_query_stats` (`last_*`, `*_grant_kb`, `*_spills`) para lo que está en caché.
  4. Use Query Store para el historial: varios planes por consulta y diferencias grandes entre el mínimo y el máximo de lecturas.
- Soluciones, de menor a mayor intervención:
  1. Dejar actuar a **IQP** en compatibilidad 160/170: **PSP** para el sesgo y **memory grant feedback** para la memoria.
  2. **Forzar un plan** o aplicar **Query Store hints** sin tocar el código.
  3. Cambiar el código con `RECOMPILE` u `OPTIMIZE FOR`.
  4. Usar **guías de plan** solo cuando no hay otra opción.
- Para estabilizar, elija el plan con el **mejor peor caso**, no necesariamente el de mejor promedio.

## Solución de problemas

| Síntoma | Causa probable | Solución |
| --- | --- | --- |
| Los conteos de 870, 707 o 897 del procedimiento 3 son muy distintos. | La copia de `AdventureWorks2025` tiene otros datos. | Use el producto con más filas en lugar de 870 y uno con menos de 50 filas en lugar de 897. |
| En el procedimiento 5 el plan de 897 ya es un *Scan*. | Estadísticas desactualizadas o carga incompleta. | Ejecute `UPDATE STATISTICS Lab06.OrderLines WITH FULLSCAN;` y repita desde el procedimiento 5. |
| En el procedimiento 6 no hay *spill* o el plan cambió. | Alguna característica de IQP sigue activa, o el plan se recompiló entre los pasos 5 y 6. | Revise la consulta de verificación del procedimiento 2 y ejecute los procedimientos 5 y 6 seguidos, sin vaciar la caché entre ellos. |
| Las consultas a Query Store no devuelven filas. | Query Store no está en `READ_WRITE` o se llenó. | Revise `actual_state_desc` y `readonly_reason` en `sys.database_query_store_options`; repita el procedimiento 2. |
| En el procedimiento 11 no hay variantes PSP. | PSP desactivado, compatibilidad inferior a 160 o falta de sesgo en el histograma. | Revise el procedimiento 10, actualice las estadísticas con `FULLSCAN` y repita el procedimiento 11 tras vaciar la caché. |
| `force_failure_count` > 0 en el procedimiento 12. | El plan forzado ya no es válido (por ejemplo, se eliminó el índice). | Revise `last_force_failure_reason_desc` y vuelva a crear el índice o fuerce otro plan. |
| En el procedimiento 13 la primera ejecución ya no hace *spill*. | El *feedback* persistido en Query Store ya corrigió la concesión. | Es el comportamiento esperado de la persistencia. Para repetir la demostración, ejecute `ALTER DATABASE AdventureWorks2025 SET QUERY_STORE CLEAR;` y repita el procedimiento 13. |
| En el procedimiento 13 los *spills* no desaparecen. | La concesión necesaria supera el máximo permitido por consulta (memoria de la VM). | Use un umbral más alto (por ejemplo, `@MinLineTotal = 2000`) para ordenar menos filas. |
| `sp_create_plan_guide` falla con el error 10507 u otro similar. | `@stmt` no coincide con la sentencia del procedimiento. | No modifique `GetOrdersByProduct_PSP` después del procedimiento 11; el script extrae el texto con `OBJECT_DEFINITION`. |
| `query_hint_failure_count` > 0 en el procedimiento 14. | El *hint* no se pudo aplicar a esa consulta. | Revise `last_query_hint_failure_reason_desc` y confirme que se eligió la consulta padre. |
| `DROP PROCEDURE` falla en el procedimiento 16. | Una guía de plan hace referencia al procedimiento. | Elimine la guía con `sp_control_plan_guide` (bloque 3 del script) y repita. |
| SSMS tarda mucho en mostrar los resultados. | Se devuelven cientos de miles de filas. | Compare `logical reads` y `CPU time`, no `elapsed time`. |
