-- [Paso 2] Crear el procedimiento de carga dbo.GenerateResourcePressure
USE AdventureWorks2025;
GO
CREATE OR ALTER PROCEDURE dbo.GenerateResourcePressure
    @DurationSeconds INT = 60
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @EndTime    DATETIME2(3) = DATEADD(SECOND, @DurationSeconds, SYSDATETIME()),
            @NextSort   DATETIME2(3) = SYSDATETIME(),
            @Iterations INT = 0,
            @OfferID    INT,
            @Lines      INT,
            @Orders     INT,
            @Revenue    MONEY,
            @RowNum     BIGINT;

    WHILE SYSDATETIME() < @EndTime
    BEGIN
        -- Promotion report: no index on SpecialOfferID (CPU + logical reads)
        SET @OfferID = 2 + ABS(CHECKSUM(NEWID())) % 15;   -- offers 2 to 16

        SELECT
            @Lines   = COUNT(*),
            @Orders  = COUNT(DISTINCT d.SalesOrderID),
            @Revenue = SUM(d.OrderQty * d.UnitPrice * (1 - d.UnitPriceDiscount))
        FROM Sales.SalesOrderDetail AS d
        WHERE d.SpecialOfferID = @OfferID;

        -- Every 5 seconds: full sort by ModifiedDate (memory grant + full read)
        IF SYSDATETIME() >= @NextSort
        BEGIN
            SELECT @RowNum = MAX(x.rn)
            FROM (
                SELECT ROW_NUMBER() OVER (ORDER BY d.ModifiedDate, d.SalesOrderDetailID) AS rn
                FROM Sales.SalesOrderDetail AS d
            ) AS x;

            SET @NextSort = DATEADD(SECOND, 5, SYSDATETIME());
        END;

        SET @Iterations += 1;
    END;

    SELECT
        @Iterations      AS iterations,
        @DurationSeconds AS duration_s,
        CAST(1.0 * @Iterations / NULLIF(@DurationSeconds, 0) AS DECIMAL(10,2)) AS iterations_per_sec;
END;
GO
