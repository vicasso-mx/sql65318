-- [Paso 3] Crear y cargar Lab06.OrderLines con distribución sesgada
USE AdventureWorks2025;
GO
DROP TABLE IF EXISTS Lab06.OrderLines;
GO
CREATE TABLE Lab06.OrderLines
(
    OrderLineID  INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_OrderLines PRIMARY KEY CLUSTERED,
    SalesOrderID INT           NOT NULL,
    CustomerID   INT           NOT NULL,
    ProductID    INT           NOT NULL,
    OrderDate    DATETIME      NOT NULL,
    OrderQty     SMALLINT      NOT NULL,
    LineTotal    DECIMAL(19,2) NOT NULL,
    Status       VARCHAR(20)   NOT NULL,
    OrderDetails VARCHAR(500)  NOT NULL
);
GO
-- 10 copies of every sales order line (natural skew of ProductID)
INSERT INTO Lab06.OrderLines WITH (TABLOCK)
    (SalesOrderID, CustomerID, ProductID, OrderDate, OrderQty, LineTotal, Status, OrderDetails)
SELECT
    h.SalesOrderID + n.n * 1000000,
    h.CustomerID,
    d.ProductID,
    DATEADD(YEAR, -n.n, h.OrderDate),
    d.OrderQty,
    CAST(d.LineTotal AS DECIMAL(19,2)),
    CASE (d.SalesOrderDetailID + n.n) % 3
        WHEN 0 THEN 'Pending'
        WHEN 1 THEN 'Shipped'
        ELSE 'Delivered'
    END,
    CAST(CONCAT(p.Name, ' | ', ISNULL(d.CarrierTrackingNumber, 'N/A'), ' | ',
                REPLICATE('Order details here ', 5)) AS VARCHAR(500))
FROM Sales.SalesOrderHeader AS h
INNER JOIN Sales.SalesOrderDetail AS d
    ON d.SalesOrderID = h.SalesOrderID
INNER JOIN Production.Product AS p
    ON p.ProductID = d.ProductID
CROSS JOIN (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) AS n(n);
GO
-- Promotional campaign: 60 extra copies of product 870 lines (extreme skew)
INSERT INTO Lab06.OrderLines WITH (TABLOCK)
    (SalesOrderID, CustomerID, ProductID, OrderDate, OrderQty, LineTotal, Status, OrderDetails)
SELECT
    h.SalesOrderID + 10000000 + c.n * 100000,
    h.CustomerID,
    d.ProductID,
    DATEADD(DAY, -c.n, h.OrderDate),
    d.OrderQty,
    CAST(d.LineTotal AS DECIMAL(19,2)),
    CASE (d.SalesOrderDetailID + c.n) % 3
        WHEN 0 THEN 'Pending'
        WHEN 1 THEN 'Shipped'
        ELSE 'Delivered'
    END,
    CAST(CONCAT(p.Name, ' | ', ISNULL(d.CarrierTrackingNumber, 'N/A'), ' | ',
                REPLICATE('Promo order line ', 5)) AS VARCHAR(500))
FROM Sales.SalesOrderHeader AS h
INNER JOIN Sales.SalesOrderDetail AS d
    ON d.SalesOrderID = h.SalesOrderID
INNER JOIN Production.Product AS p
    ON p.ProductID = d.ProductID
CROSS JOIN (SELECT TOP (60) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS n
            FROM sys.all_objects) AS c
WHERE d.ProductID = 870;
GO
-- Non-covering index on ProductID (on purpose)
CREATE NONCLUSTERED INDEX IX_OrderLines_ProductID
ON Lab06.OrderLines (ProductID);
GO
-- Statistics used by step 9
CREATE STATISTICS st_OrderLines_LineTotal
ON Lab06.OrderLines (LineTotal) WITH FULLSCAN;
GO
UPDATE STATISTICS Lab06.OrderLines WITH FULLSCAN;
GO
