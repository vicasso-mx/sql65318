-- [Aislamiento · B1] Ejecutar en Sesión B
SELECT SalesOrderID, Comment, RevisionNumber, Status
FROM Sales.SalesOrderHeader
WHERE SalesOrderID = 43660;
