/* 04: core tables with keys, foreign keys and the Week 1 rules as constraints.
   Every core row carries source_id and batch_id. Safe to rerun. */

IF OBJECT_ID(N'core.institutions', N'U') IS NULL
BEGIN
    CREATE TABLE core.institutions (
        institution_id    NVARCHAR(20)  NOT NULL CONSTRAINT PK_institutions PRIMARY KEY,   -- file ID, e.g. US-0001
        institution_name  NVARCHAR(200) NOT NULL,
        country           CHAR(2)       NOT NULL CONSTRAINT CK_institutions_country CHECK (country IN ('US', 'CA')),
        institution_type  NVARCHAR(30)  NOT NULL
            CONSTRAINT CK_institutions_type CHECK (institution_type IN
                (N'university', N'public_college', N'private_career_college')),
        primary_region    NVARCHAR(10)  NOT NULL,   -- only meaningful together with country
        primary_city      NVARCHAR(100) NOT NULL,   -- display only; rollups use campus city
        source_id         NVARCHAR(60)  NOT NULL CONSTRAINT FK_institutions_source REFERENCES meta.source (source_id),
        batch_id          NVARCHAR(30)  NOT NULL CONSTRAINT FK_institutions_batch  REFERENCES meta.load_batch (batch_id)
    );
END;
GO

IF OBJECT_ID(N'core.campuses', N'U') IS NULL
BEGIN
    CREATE TABLE core.campuses (
        campus_id       NVARCHAR(30)  NOT NULL CONSTRAINT PK_campuses PRIMARY KEY,         -- e.g. US-0001-C1
        institution_id  NVARCHAR(20)  NOT NULL CONSTRAINT FK_campuses_institution REFERENCES core.institutions (institution_id),
        country         CHAR(2)       NOT NULL CONSTRAINT CK_campuses_country CHECK (country IN ('US', 'CA')),  -- from the institution
        region          NVARCHAR(10)  NOT NULL,
        city            NVARCHAR(100) NOT NULL,
        is_main_campus  BIT           NULL,       -- open decision; left blank
        source_id       NVARCHAR(60)  NOT NULL CONSTRAINT FK_campuses_source REFERENCES meta.source (source_id),
        batch_id        NVARCHAR(30)  NOT NULL CONSTRAINT FK_campuses_batch  REFERENCES meta.load_batch (batch_id)
    );
    CREATE INDEX IX_campuses_city_key ON core.campuses (country, region, city);   -- city key
    CREATE INDEX IX_campuses_institution ON core.campuses (institution_id);
END;
GO

IF OBJECT_ID(N'core.disciplines', N'U') IS NULL
BEGIN
    CREATE TABLE core.disciplines (
        discipline   NVARCHAR(30)  NOT NULL CONSTRAINT PK_disciplines PRIMARY KEY,
        cip_mapping  NVARCHAR(200) NULL          -- added later by Intern 4
    );
END;
GO

-- Seed the 8 discipline groups (adds only missing ones).
INSERT INTO core.disciplines (discipline)
SELECT v.discipline
FROM (VALUES (N'Arts'), (N'Business'), (N'Computing'), (N'Education'),
             (N'Engineering'), (N'Health'), (N'Science'), (N'Trades')) AS v (discipline)
WHERE NOT EXISTS (SELECT 1 FROM core.disciplines d WHERE d.discipline = v.discipline);
GO

IF OBJECT_ID(N'core.programs', N'U') IS NULL
BEGIN
    CREATE TABLE core.programs (
        program_id   NVARCHAR(40)  NOT NULL CONSTRAINT PK_programs PRIMARY KEY,   -- e.g. US-0001-C1-P1
        campus_id    NVARCHAR(30)  NOT NULL CONSTRAINT FK_programs_campus REFERENCES core.campuses (campus_id),
        discipline   NVARCHAR(30)  NOT NULL CONSTRAINT FK_programs_discipline REFERENCES core.disciplines (discipline),
        credential   NVARCHAR(20)  NOT NULL
            CONSTRAINT CK_programs_credential CHECK (credential IN (N'Certificate', N'Diploma', N'Degree')),
        wil_flag     TINYINT       NOT NULL CONSTRAINT CK_programs_wil CHECK (wil_flag IN (0, 1)),
        source_id    NVARCHAR(60)  NOT NULL CONSTRAINT FK_programs_source REFERENCES meta.source (source_id),
        batch_id     NVARCHAR(30)  NOT NULL CONSTRAINT FK_programs_batch  REFERENCES meta.load_batch (batch_id)
    );
    CREATE INDEX IX_programs_campus ON core.programs (campus_id);
END;
GO

IF OBJECT_ID(N'core.campus_enrollment', N'U') IS NULL
BEGIN
    CREATE TABLE core.campus_enrollment (
        campus_id         NVARCHAR(30)  NOT NULL CONSTRAINT FK_enrollment_campus REFERENCES core.campuses (campus_id),
        academic_year     SMALLINT      NOT NULL CONSTRAINT CK_enrollment_year CHECK (academic_year BETWEEN 1990 AND 2100),
        measure           NVARCHAR(30)  NOT NULL
            CONSTRAINT CK_enrollment_measure CHECK (measure IN (N'annual_headcount', N'fall_headcount')),
        headcount         INT           NULL CONSTRAINT CK_enrollment_headcount CHECK (headcount >= 0),
        reporting_status  NVARCHAR(10)  NOT NULL
            CONSTRAINT CK_enrollment_status CHECK (reporting_status IN (N'reported', N'missing')),
        source_id         NVARCHAR(60)  NOT NULL CONSTRAINT FK_enrollment_source REFERENCES meta.source (source_id),
        batch_id          NVARCHAR(30)  NOT NULL CONSTRAINT FK_enrollment_batch  REFERENCES meta.load_batch (batch_id),
        CONSTRAINT PK_campus_enrollment PRIMARY KEY (campus_id, academic_year, measure),
        -- blank headcount <=> status 'missing' (never zero-filled)
        CONSTRAINT CK_enrollment_status_agrees CHECK (
            (reporting_status = N'reported' AND headcount IS NOT NULL)
            OR (reporting_status = N'missing' AND headcount IS NULL))
    );
END;
GO
