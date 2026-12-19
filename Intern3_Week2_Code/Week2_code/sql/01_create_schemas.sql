/* Swatcloud College Outreach Engine - Week 2
   01: schemas
   meta = source register, load log, review queue
   stg  = raw copies of the files, one batch at a time
   core = validated, typed tables with keys and constraints
   Target: SQL Server 2016 SP1 or later, or Azure SQL Database. Safe to rerun. */

IF SCHEMA_ID(N'meta') IS NULL EXEC (N'CREATE SCHEMA meta');
GO
IF SCHEMA_ID(N'stg') IS NULL EXEC (N'CREATE SCHEMA stg');
GO
IF SCHEMA_ID(N'core') IS NULL EXEC (N'CREATE SCHEMA core');
GO
