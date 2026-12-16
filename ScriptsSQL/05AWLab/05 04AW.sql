-- [Umbral] Ejecutar en Monitor
EXEC sp_configure 'show advanced options', 1;
RECONFIGURE;
EXEC sp_configure 'blocked process threshold', 5;
RECONFIGURE;
EXEC sp_configure 'blocked process threshold';
