/* 02: source register, load log and review queue. Safe to rerun. */

IF OBJECT_ID(N'meta.source', N'U') IS NULL
BEGIN
    CREATE TABLE meta.source (
        source_id        NVARCHAR(60)   NOT NULL CONSTRAINT PK_source PRIMARY KEY,
        source_name      NVARCHAR(200)  NOT NULL,
        publisher        NVARCHAR(200)  NOT NULL,
        source_category  NVARCHAR(30)   NOT NULL
            CONSTRAINT CK_source_category CHECK (source_category IN
                (N'directory', N'enrollment', N'program', N'evidence', N'labour_market',
                 N'outreach', N'features', N'qa_fixture')),
        is_synthetic     BIT            NOT NULL,
        access_url       NVARCHAR(500)  NULL,
        reporting_year   NVARCHAR(20)   NULL,
        retrieval_date   DATE           NOT NULL,
        file_checksum    CHAR(64)       NULL,   -- SHA-256 of the raw file, hex
        coverage_notes   NVARCHAR(1000) NULL,
        owner_intern     NVARCHAR(50)   NOT NULL,
        registered_at    DATETIME2(0)   NOT NULL CONSTRAINT DF_source_registered_at DEFAULT SYSUTCDATETIME()
    );
END;
GO

IF OBJECT_ID(N'meta.load_batch', N'U') IS NULL
BEGIN
    CREATE TABLE meta.load_batch (
        batch_id        NVARCHAR(30)  NOT NULL CONSTRAINT PK_load_batch PRIMARY KEY,   -- BAT-yyyymmdd-nnn
        source_id       NVARCHAR(60)  NOT NULL CONSTRAINT FK_load_batch_source REFERENCES meta.source (source_id),
        started_at      DATETIME2(0)  NOT NULL CONSTRAINT DF_load_batch_started DEFAULT SYSUTCDATETIME(),
        finished_at     DATETIME2(0)  NULL,
        code_version    NVARCHAR(40)  NOT NULL,
        rows_received   INT           NOT NULL CONSTRAINT DF_load_batch_received  DEFAULT 0,
        rows_loaded     INT           NOT NULL CONSTRAINT DF_load_batch_loaded    DEFAULT 0,
        rows_excluded   INT           NOT NULL CONSTRAINT DF_load_batch_excluded  DEFAULT 0,
        rows_unmatched  INT           NOT NULL CONSTRAINT DF_load_batch_unmatched DEFAULT 0,
        status          NVARCHAR(10)  NOT NULL CONSTRAINT DF_load_batch_status DEFAULT N'running'
            CONSTRAINT CK_load_batch_status CHECK (status IN (N'running', N'success', N'partial', N'failed')),
        notes           NVARCHAR(1000) NULL,
        CONSTRAINT CK_load_batch_counts CHECK (
            status IN (N'running', N'failed')
            OR rows_received = rows_loaded + rows_excluded + rows_unmatched)
    );
END;
GO

IF OBJECT_ID(N'meta.record_review_queue', N'U') IS NULL
BEGIN
    CREATE TABLE meta.record_review_queue (
        review_id        INT IDENTITY(1, 1) NOT NULL CONSTRAINT PK_record_review_queue PRIMARY KEY,
        source_id        NVARCHAR(60)  NOT NULL CONSTRAINT FK_review_source REFERENCES meta.source (source_id),
        batch_id         NVARCHAR(30)  NOT NULL CONSTRAINT FK_review_batch  REFERENCES meta.load_batch (batch_id),
        table_name       NVARCHAR(128) NOT NULL,     -- core table the row was meant for
        source_row_number INT          NOT NULL,     -- line in the file (header = 1)
        record_key       NVARCHAR(200) NULL,         -- the row's ID or key, as supplied
        reason_code      NVARCHAR(30)  NOT NULL
            CONSTRAINT CK_review_reason CHECK (reason_code IN
                (N'orphan_parent', N'duplicate_key', N'status_mismatch', N'invalid_value',
                 N'missing_required', N'excluded_out_of_scope')),
        detail           NVARCHAR(400) NULL,
        status           NVARCHAR(10)  NOT NULL CONSTRAINT DF_review_status DEFAULT N'open'
            CONSTRAINT CK_review_status CHECK (status IN (N'open', N'resolved', N'wont_fix')),
        resolution_note  NVARCHAR(1000) NULL,
        reviewer         NVARCHAR(100) NULL,
        raised_at        DATETIME2(0)  NOT NULL CONSTRAINT DF_review_raised DEFAULT SYSUTCDATETIME()
    );
    CREATE INDEX IX_review_batch ON meta.record_review_queue (batch_id);
END;
GO
