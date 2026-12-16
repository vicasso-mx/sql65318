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
