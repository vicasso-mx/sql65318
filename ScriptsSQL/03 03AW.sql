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
