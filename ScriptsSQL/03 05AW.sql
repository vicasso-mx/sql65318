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
