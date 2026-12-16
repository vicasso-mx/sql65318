-- [Paso 13] Repetir la carga con el índice
USE AdventureWorks2025;
GO
EXEC dbo.GenerateResourcePressure @DurationSeconds = 60;
GO
