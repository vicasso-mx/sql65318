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
