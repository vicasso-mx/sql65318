-- [Escenario 2 · B1] Ejecutar en Sesión B
SET DEADLOCK_PRIORITY LOW;
BEGIN TRANSACTION;

UPDATE Production.Product
SET ListPrice = ListPrice * 1.05,
    ModifiedDate = SYSDATETIME()
WHERE ProductID = 707;

SELECT N'B1: producto 707 bloqueado' AS paso;
