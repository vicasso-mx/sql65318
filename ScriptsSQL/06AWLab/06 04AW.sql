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
