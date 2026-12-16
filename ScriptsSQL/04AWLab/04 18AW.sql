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
