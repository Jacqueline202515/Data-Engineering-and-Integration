/* 05: procedures for the source register and the load log. Safe to rerun. */

CREATE OR ALTER PROCEDURE meta.usp_register_source
    @source_id       NVARCHAR(60),
    @source_name     NVARCHAR(200),
    @publisher       NVARCHAR(200),
    @source_category NVARCHAR(30),
    @is_synthetic    BIT,
    @retrieval_date  DATE,
    @owner_intern    NVARCHAR(50),
    @file_checksum   CHAR(64)       = NULL,
    @access_url      NVARCHAR(500)  = NULL,
    @reporting_year  NVARCHAR(20)   = NULL,
    @coverage_notes  NVARCHAR(1000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    MERGE meta.source AS t
    USING (SELECT @source_id AS source_id) AS s
       ON t.source_id = s.source_id
    WHEN MATCHED THEN UPDATE SET
         source_name = @source_name, publisher = @publisher, source_category = @source_category,
         is_synthetic = @is_synthetic, retrieval_date = @retrieval_date, owner_intern = @owner_intern,
         file_checksum = @file_checksum, access_url = @access_url, reporting_year = @reporting_year,
         coverage_notes = @coverage_notes
    WHEN NOT MATCHED THEN INSERT
         (source_id, source_name, publisher, source_category, is_synthetic, retrieval_date, owner_intern,
          file_checksum, access_url, reporting_year, coverage_notes)
         VALUES
         (@source_id, @source_name, @publisher, @source_category, @is_synthetic, @retrieval_date, @owner_intern,
          @file_checksum, @access_url, @reporting_year, @coverage_notes);
END;
GO

CREATE OR ALTER PROCEDURE meta.usp_start_batch
    @source_id    NVARCHAR(60),
    @code_version NVARCHAR(40),
    @batch_id     NVARCHAR(30) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    IF NOT EXISTS (SELECT 1 FROM meta.source WHERE source_id = @source_id)
        THROW 50010, N'usp_start_batch: source_id is not in meta.source. Register the source first.', 1;

    DECLARE @prefix NVARCHAR(13) = N'BAT-' + CONVERT(NCHAR(8), SYSUTCDATETIME(), 112) + N'-';   -- BAT-yyyymmdd-
    BEGIN TRAN;
        DECLARE @next INT = 1 + (SELECT COUNT(*) FROM meta.load_batch WITH (UPDLOCK, HOLDLOCK)
                                 WHERE batch_id LIKE @prefix + N'%');
        SET @batch_id = @prefix + RIGHT(N'000' + CAST(@next AS NVARCHAR(10)), 3);
        INSERT INTO meta.load_batch (batch_id, source_id, code_version) VALUES (@batch_id, @source_id, @code_version);
    COMMIT;
END;
GO

CREATE OR ALTER PROCEDURE meta.usp_fail_batch
    @batch_id NVARCHAR(30),
    @notes    NVARCHAR(1000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE meta.load_batch
       SET status = N'failed', finished_at = SYSUTCDATETIME(), notes = LEFT(@notes, 1000)
     WHERE batch_id = @batch_id;
END;
GO
