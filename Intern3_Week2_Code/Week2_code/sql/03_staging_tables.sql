/* 03: staging tables. One per source file, every column kept as raw text exactly as read.
   Staging holds one batch at a time: the job clears a table before loading a new batch.
   Safe to rerun. */

IF OBJECT_ID(N'stg.institutions', N'U') IS NULL
BEGIN
    CREATE TABLE stg.institutions (
        batch_id          NVARCHAR(30)  NOT NULL,
        source_row_number INT           NOT NULL,
        institution_id    NVARCHAR(400) NULL,
        institution_name  NVARCHAR(400) NULL,
        country           NVARCHAR(400) NULL,
        institution_type  NVARCHAR(400) NULL,
        primary_region    NVARCHAR(400) NULL,
        primary_city      NVARCHAR(400) NULL,
        split_group       NVARCHAR(400) NULL,   -- kept in staging; not promoted to core.institutions
        loaded_at         DATETIME2(0)  NOT NULL CONSTRAINT DF_stg_institutions_loaded DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_stg_institutions PRIMARY KEY (batch_id, source_row_number)
    );
END;
GO

IF OBJECT_ID(N'stg.campuses', N'U') IS NULL
BEGIN
    CREATE TABLE stg.campuses (
        batch_id          NVARCHAR(30)  NOT NULL,
        source_row_number INT           NOT NULL,
        campus_id         NVARCHAR(400) NULL,
        institution_id    NVARCHAR(400) NULL,
        region            NVARCHAR(400) NULL,
        city              NVARCHAR(400) NULL,
        loaded_at         DATETIME2(0)  NOT NULL CONSTRAINT DF_stg_campuses_loaded DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_stg_campuses PRIMARY KEY (batch_id, source_row_number)
    );
END;
GO

IF OBJECT_ID(N'stg.campus_enrollment', N'U') IS NULL
BEGIN
    CREATE TABLE stg.campus_enrollment (
        batch_id          NVARCHAR(30)  NOT NULL,
        source_row_number INT           NOT NULL,
        campus_id         NVARCHAR(400) NULL,
        academic_year     NVARCHAR(400) NULL,
        headcount         NVARCHAR(400) NULL,
        reporting_status  NVARCHAR(400) NULL,
        loaded_at         DATETIME2(0)  NOT NULL CONSTRAINT DF_stg_enrollment_loaded DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_stg_campus_enrollment PRIMARY KEY (batch_id, source_row_number)
    );
END;
GO

IF OBJECT_ID(N'stg.programs', N'U') IS NULL
BEGIN
    CREATE TABLE stg.programs (
        batch_id          NVARCHAR(30)  NOT NULL,
        source_row_number INT           NOT NULL,
        campus_id         NVARCHAR(400) NULL,
        program_id        NVARCHAR(400) NULL,
        discipline        NVARCHAR(400) NULL,
        credential        NVARCHAR(400) NULL,
        wil_flag          NVARCHAR(400) NULL,
        loaded_at         DATETIME2(0)  NOT NULL CONSTRAINT DF_stg_programs_loaded DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_stg_programs PRIMARY KEY (batch_id, source_row_number)
    );
END;
GO
