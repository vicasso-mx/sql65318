-- [Paso 3] Vaciar el buffer pool y ejecutar la carga (ventana 1)
USE AdventureWorks2025;
GO
CHECKPOINT;
DBCC DROPCLEANBUFFERS;
GO
EXEC dbo.GenerateResourcePressure @DurationSeconds = 60;
