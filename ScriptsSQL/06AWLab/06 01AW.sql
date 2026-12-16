-- [Paso 1] Verificar AdventureWorks2025 y anotar su configuración inicial
SELECT SERVERPROPERTY('ProductVersion') AS product_version,
       SERVERPROPERTY('ProductMajorVersion') AS product_major_version,
       SERVERPROPERTY('Edition') AS edition;

SELECT name,
       compatibility_level,
       is_query_store_on,
       recovery_model_desc,
       state_desc
FROM sys.databases
WHERE name = N'AdventureWorks2025';
