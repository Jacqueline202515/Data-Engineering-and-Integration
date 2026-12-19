/* 06: promote procedures. Each one moves one staging batch into its core table:
     1. trims every value and turns empty text into NULL
     2. gives each row a reason code if it breaks a rule (first rule broken wins)
     3. writes rejected rows to meta.record_review_queue
     4. MERGEs valid rows into core (insert new, update changed, leave unchanged)
     5. records received / loaded / excluded / unmatched counts in meta.load_batch
   Everything runs in one transaction; on error the batch is marked 'failed' and the error is re-raised.
   Run order: institutions -> campuses -> programs, campus_enrollment. Safe to rerun. */

------------------------------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE core.usp_promote_institutions
    @batch_id NVARCHAR(30)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @source_id NVARCHAR(60) =
        (SELECT source_id FROM meta.load_batch WHERE batch_id = @batch_id AND status = N'running');
    IF @source_id IS NULL
        THROW 50020, N'usp_promote_institutions: batch not found or not in running status.', 1;

    BEGIN TRY
        BEGIN TRAN;

        WITH t AS (
            SELECT source_row_number,
                   NULLIF(LTRIM(RTRIM(institution_id)),   N'') AS institution_id,
                   NULLIF(LTRIM(RTRIM(institution_name)), N'') AS institution_name,
                   NULLIF(LTRIM(RTRIM(country)),          N'') AS country,
                   NULLIF(LTRIM(RTRIM(institution_type)), N'') AS institution_type,
                   NULLIF(LTRIM(RTRIM(primary_region)),   N'') AS primary_region,
                   NULLIF(LTRIM(RTRIM(primary_city)),     N'') AS primary_city
            FROM stg.institutions
            WHERE batch_id = @batch_id
        )
        SELECT t.*, COUNT(*) OVER (PARTITION BY t.institution_id) AS key_count
        INTO #rows
        FROM t;

        SELECT r.*, v.reason_code, v.detail
        INTO #chk
        FROM #rows AS r
        CROSS APPLY (SELECT
            CASE
                WHEN r.institution_id IS NULL OR r.institution_name IS NULL OR r.country IS NULL
                  OR r.institution_type IS NULL OR r.primary_region IS NULL OR r.primary_city IS NULL THEN N'missing_required'
                WHEN r.key_count > 1 THEN N'duplicate_key'
                WHEN r.country NOT IN (N'US', N'CA') THEN N'invalid_value'
                WHEN r.institution_type NOT IN (N'university', N'public_college', N'private_career_college') THEN N'invalid_value'
                WHEN LEN(r.institution_id) > 20 OR LEN(r.institution_name) > 200
                  OR LEN(r.primary_region) > 10 OR LEN(r.primary_city) > 100 THEN N'invalid_value'
            END AS reason_code,
            CASE
                WHEN r.institution_id IS NULL OR r.institution_name IS NULL OR r.country IS NULL
                  OR r.institution_type IS NULL OR r.primary_region IS NULL OR r.primary_city IS NULL THEN N'a required column is blank'
                WHEN r.key_count > 1 THEN N'institution_id appears more than once in this file'
                WHEN r.country NOT IN (N'US', N'CA') THEN N'country must be US or CA'
                WHEN r.institution_type NOT IN (N'university', N'public_college', N'private_career_college') THEN N'unknown institution_type'
                WHEN LEN(r.institution_id) > 20 OR LEN(r.institution_name) > 200
                  OR LEN(r.primary_region) > 10 OR LEN(r.primary_city) > 100 THEN N'value longer than the column allows'
            END AS detail) AS v;

        INSERT INTO meta.record_review_queue (source_id, batch_id, table_name, source_row_number, record_key, reason_code, detail)
        SELECT @source_id, @batch_id, N'core.institutions', source_row_number, institution_id, reason_code, detail
        FROM #chk WHERE reason_code IS NOT NULL;

        MERGE core.institutions AS t
        USING (SELECT institution_id, institution_name, country, institution_type, primary_region, primary_city
               FROM #chk WHERE reason_code IS NULL) AS s
           ON t.institution_id = s.institution_id
        WHEN MATCHED AND EXISTS (SELECT s.institution_name, s.country, s.institution_type, s.primary_region, s.primary_city
                                 EXCEPT
                                 SELECT t.institution_name, t.country, t.institution_type, t.primary_region, t.primary_city)
            THEN UPDATE SET institution_name = s.institution_name, country = s.country, institution_type = s.institution_type,
                            primary_region = s.primary_region, primary_city = s.primary_city,
                            source_id = @source_id, batch_id = @batch_id
        WHEN NOT MATCHED BY TARGET
            THEN INSERT (institution_id, institution_name, country, institution_type, primary_region, primary_city, source_id, batch_id)
                 VALUES (s.institution_id, s.institution_name, s.country, s.institution_type, s.primary_region, s.primary_city, @source_id, @batch_id);

        DECLARE @received INT = (SELECT COUNT(*) FROM #chk),
                @loaded   INT = (SELECT COUNT(*) FROM #chk WHERE reason_code IS NULL),
                @unmatched INT = (SELECT COUNT(*) FROM #chk WHERE reason_code = N'orphan_parent');
        UPDATE meta.load_batch
           SET rows_received = @received, rows_loaded = @loaded, rows_unmatched = @unmatched,
               rows_excluded = @received - @loaded - @unmatched,
               status = CASE WHEN @received = @loaded THEN N'success' ELSE N'partial' END,
               finished_at = SYSUTCDATETIME()
         WHERE batch_id = @batch_id;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        DECLARE @msg NVARCHAR(1000) = ERROR_MESSAGE();
        EXEC meta.usp_fail_batch @batch_id = @batch_id, @notes = @msg;
        THROW;
    END CATCH;

    SELECT batch_id, status, rows_received, rows_loaded, rows_excluded, rows_unmatched
    FROM meta.load_batch WHERE batch_id = @batch_id;
END;
GO

------------------------------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE core.usp_promote_campuses
    @batch_id NVARCHAR(30)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @source_id NVARCHAR(60) =
        (SELECT source_id FROM meta.load_batch WHERE batch_id = @batch_id AND status = N'running');
    IF @source_id IS NULL
        THROW 50021, N'usp_promote_campuses: batch not found or not in running status.', 1;

    BEGIN TRY
        BEGIN TRAN;

        WITH t AS (
            SELECT source_row_number,
                   NULLIF(LTRIM(RTRIM(campus_id)),      N'') AS campus_id,
                   NULLIF(LTRIM(RTRIM(institution_id)), N'') AS institution_id,
                   NULLIF(LTRIM(RTRIM(region)),         N'') AS region,
                   NULLIF(LTRIM(RTRIM(city)),           N'') AS city
            FROM stg.campuses
            WHERE batch_id = @batch_id
        )
        SELECT t.*,
               i.country,                                         -- campus country comes from its institution
               CASE WHEN i.institution_id IS NULL THEN 0 ELSE 1 END AS parent_found,
               COUNT(*) OVER (PARTITION BY t.campus_id) AS key_count
        INTO #rows
        FROM t
        LEFT JOIN core.institutions AS i ON i.institution_id = t.institution_id;

        SELECT r.*, v.reason_code, v.detail
        INTO #chk
        FROM #rows AS r
        CROSS APPLY (SELECT
            CASE
                WHEN r.campus_id IS NULL OR r.institution_id IS NULL OR r.region IS NULL OR r.city IS NULL THEN N'missing_required'
                WHEN r.key_count > 1 THEN N'duplicate_key'
                WHEN r.parent_found = 0 THEN N'orphan_parent'
                WHEN LEN(r.campus_id) > 30 OR LEN(r.region) > 10 OR LEN(r.city) > 100 THEN N'invalid_value'
            END AS reason_code,
            CASE
                WHEN r.campus_id IS NULL OR r.institution_id IS NULL OR r.region IS NULL OR r.city IS NULL THEN N'a required column is blank'
                WHEN r.key_count > 1 THEN N'campus_id appears more than once in this file'
                WHEN r.parent_found = 0 THEN N'institution_id not found in core.institutions'
                WHEN LEN(r.campus_id) > 30 OR LEN(r.region) > 10 OR LEN(r.city) > 100 THEN N'value longer than the column allows'
            END AS detail) AS v;

        INSERT INTO meta.record_review_queue (source_id, batch_id, table_name, source_row_number, record_key, reason_code, detail)
        SELECT @source_id, @batch_id, N'core.campuses', source_row_number, campus_id, reason_code, detail
        FROM #chk WHERE reason_code IS NOT NULL;

        MERGE core.campuses AS t
        USING (SELECT campus_id, institution_id, country, region, city FROM #chk WHERE reason_code IS NULL) AS s
           ON t.campus_id = s.campus_id
        WHEN MATCHED AND EXISTS (SELECT s.institution_id, s.country, s.region, s.city
                                 EXCEPT
                                 SELECT t.institution_id, t.country, t.region, t.city)
            THEN UPDATE SET institution_id = s.institution_id, country = s.country, region = s.region, city = s.city,
                            source_id = @source_id, batch_id = @batch_id
        WHEN NOT MATCHED BY TARGET
            THEN INSERT (campus_id, institution_id, country, region, city, source_id, batch_id)
                 VALUES (s.campus_id, s.institution_id, s.country, s.region, s.city, @source_id, @batch_id);

        DECLARE @received INT = (SELECT COUNT(*) FROM #chk),
                @loaded   INT = (SELECT COUNT(*) FROM #chk WHERE reason_code IS NULL),
                @unmatched INT = (SELECT COUNT(*) FROM #chk WHERE reason_code = N'orphan_parent');
        UPDATE meta.load_batch
           SET rows_received = @received, rows_loaded = @loaded, rows_unmatched = @unmatched,
               rows_excluded = @received - @loaded - @unmatched,
               status = CASE WHEN @received = @loaded THEN N'success' ELSE N'partial' END,
               finished_at = SYSUTCDATETIME()
         WHERE batch_id = @batch_id;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        DECLARE @msg NVARCHAR(1000) = ERROR_MESSAGE();
        EXEC meta.usp_fail_batch @batch_id = @batch_id, @notes = @msg;
        THROW;
    END CATCH;

    SELECT batch_id, status, rows_received, rows_loaded, rows_excluded, rows_unmatched
    FROM meta.load_batch WHERE batch_id = @batch_id;
END;
GO

------------------------------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE core.usp_promote_programs
    @batch_id NVARCHAR(30)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @source_id NVARCHAR(60) =
        (SELECT source_id FROM meta.load_batch WHERE batch_id = @batch_id AND status = N'running');
    IF @source_id IS NULL
        THROW 50022, N'usp_promote_programs: batch not found or not in running status.', 1;

    BEGIN TRY
        BEGIN TRAN;

        WITH t AS (
            SELECT source_row_number,
                   NULLIF(LTRIM(RTRIM(campus_id)),  N'') AS campus_id,
                   NULLIF(LTRIM(RTRIM(program_id)), N'') AS program_id,
                   NULLIF(LTRIM(RTRIM(discipline)), N'') AS discipline,
                   NULLIF(LTRIM(RTRIM(credential)), N'') AS credential,
                   NULLIF(LTRIM(RTRIM(wil_flag)),   N'') AS wil_flag
            FROM stg.programs
            WHERE batch_id = @batch_id
        )
        SELECT t.*,
               CASE WHEN c.campus_id IS NULL THEN 0 ELSE 1 END AS parent_found,
               CASE WHEN d.discipline IS NULL THEN 0 ELSE 1 END AS discipline_found,
               COUNT(*) OVER (PARTITION BY t.program_id) AS key_count
        INTO #rows
        FROM t
        LEFT JOIN core.campuses    AS c ON c.campus_id  = t.campus_id
        LEFT JOIN core.disciplines AS d ON d.discipline = t.discipline;

        SELECT r.*, v.reason_code, v.detail
        INTO #chk
        FROM #rows AS r
        CROSS APPLY (SELECT
            CASE
                WHEN r.campus_id IS NULL OR r.program_id IS NULL OR r.discipline IS NULL
                  OR r.credential IS NULL OR r.wil_flag IS NULL THEN N'missing_required'
                WHEN r.key_count > 1 THEN N'duplicate_key'
                WHEN r.parent_found = 0 THEN N'orphan_parent'
                WHEN r.discipline_found = 0 THEN N'invalid_value'
                WHEN r.credential NOT IN (N'Certificate', N'Diploma', N'Degree') THEN N'invalid_value'
                WHEN r.wil_flag NOT IN (N'0', N'1') THEN N'invalid_value'
                WHEN LEN(r.program_id) > 40 THEN N'invalid_value'
            END AS reason_code,
            CASE
                WHEN r.campus_id IS NULL OR r.program_id IS NULL OR r.discipline IS NULL
                  OR r.credential IS NULL OR r.wil_flag IS NULL THEN N'a required column is blank'
                WHEN r.key_count > 1 THEN N'program_id appears more than once in this file'
                WHEN r.parent_found = 0 THEN N'campus_id not found in core.campuses'
                WHEN r.discipline_found = 0 THEN N'discipline is not one of the 8 groups'
                WHEN r.credential NOT IN (N'Certificate', N'Diploma', N'Degree') THEN N'unknown credential'
                WHEN r.wil_flag NOT IN (N'0', N'1') THEN N'wil_flag must be 0 or 1'
                WHEN LEN(r.program_id) > 40 THEN N'value longer than the column allows'
            END AS detail) AS v;

        INSERT INTO meta.record_review_queue (source_id, batch_id, table_name, source_row_number, record_key, reason_code, detail)
        SELECT @source_id, @batch_id, N'core.programs', source_row_number, program_id, reason_code, detail
        FROM #chk WHERE reason_code IS NOT NULL;

        MERGE core.programs AS t
        USING (SELECT program_id, campus_id, discipline, credential, CAST(wil_flag AS TINYINT) AS wil_flag
               FROM #chk WHERE reason_code IS NULL) AS s
           ON t.program_id = s.program_id
        WHEN MATCHED AND EXISTS (SELECT s.campus_id, s.discipline, s.credential, s.wil_flag
                                 EXCEPT
                                 SELECT t.campus_id, t.discipline, t.credential, t.wil_flag)
            THEN UPDATE SET campus_id = s.campus_id, discipline = s.discipline, credential = s.credential,
                            wil_flag = s.wil_flag, source_id = @source_id, batch_id = @batch_id
        WHEN NOT MATCHED BY TARGET
            THEN INSERT (program_id, campus_id, discipline, credential, wil_flag, source_id, batch_id)
                 VALUES (s.program_id, s.campus_id, s.discipline, s.credential, s.wil_flag, @source_id, @batch_id);

        DECLARE @received INT = (SELECT COUNT(*) FROM #chk),
                @loaded   INT = (SELECT COUNT(*) FROM #chk WHERE reason_code IS NULL),
                @unmatched INT = (SELECT COUNT(*) FROM #chk WHERE reason_code = N'orphan_parent');
        UPDATE meta.load_batch
           SET rows_received = @received, rows_loaded = @loaded, rows_unmatched = @unmatched,
               rows_excluded = @received - @loaded - @unmatched,
               status = CASE WHEN @received = @loaded THEN N'success' ELSE N'partial' END,
               finished_at = SYSUTCDATETIME()
         WHERE batch_id = @batch_id;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        DECLARE @msg NVARCHAR(1000) = ERROR_MESSAGE();
        EXEC meta.usp_fail_batch @batch_id = @batch_id, @notes = @msg;
        THROW;
    END CATCH;

    SELECT batch_id, status, rows_received, rows_loaded, rows_excluded, rows_unmatched
    FROM meta.load_batch WHERE batch_id = @batch_id;
END;
GO

------------------------------------------------------------------------------------------------
CREATE OR ALTER PROCEDURE core.usp_promote_campus_enrollment
    @batch_id NVARCHAR(30),
    @measure  NVARCHAR(30) = N'annual_headcount'   -- working assumption until confirmed
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @source_id NVARCHAR(60) =
        (SELECT source_id FROM meta.load_batch WHERE batch_id = @batch_id AND status = N'running');
    IF @source_id IS NULL
        THROW 50023, N'usp_promote_campus_enrollment: batch not found or not in running status.', 1;
    IF @measure NOT IN (N'annual_headcount', N'fall_headcount')
        THROW 50024, N'usp_promote_campus_enrollment: @measure must be annual_headcount or fall_headcount.', 1;

    BEGIN TRY
        BEGIN TRAN;

        WITH t AS (
            SELECT source_row_number,
                   NULLIF(LTRIM(RTRIM(campus_id)),        N'') AS campus_id,
                   NULLIF(LTRIM(RTRIM(academic_year)),    N'') AS academic_year_text,
                   NULLIF(LTRIM(RTRIM(headcount)),        N'') AS headcount_text,
                   NULLIF(LTRIM(RTRIM(reporting_status)), N'') AS reporting_status
            FROM stg.campus_enrollment
            WHERE batch_id = @batch_id
        )
        SELECT t.*,
               TRY_CAST(t.academic_year_text AS SMALLINT) AS academic_year,
               TRY_CAST(t.headcount_text AS INT)          AS headcount,
               CASE WHEN c.campus_id IS NULL THEN 0 ELSE 1 END AS parent_found,
               COUNT(*) OVER (PARTITION BY t.campus_id, t.academic_year_text) AS key_count
        INTO #rows
        FROM t
        LEFT JOIN core.campuses AS c ON c.campus_id = t.campus_id;

        SELECT r.*, v.reason_code, v.detail
        INTO #chk
        FROM #rows AS r
        CROSS APPLY (SELECT
            CASE
                WHEN r.campus_id IS NULL OR r.academic_year_text IS NULL OR r.reporting_status IS NULL THEN N'missing_required'
                WHEN r.key_count > 1 THEN N'duplicate_key'
                WHEN r.parent_found = 0 THEN N'orphan_parent'
                WHEN r.academic_year IS NULL OR r.academic_year NOT BETWEEN 1990 AND 2100 THEN N'invalid_value'
                WHEN r.reporting_status NOT IN (N'reported', N'missing') THEN N'invalid_value'
                WHEN r.headcount_text IS NOT NULL AND (r.headcount IS NULL OR r.headcount < 0) THEN N'invalid_value'
                WHEN (r.reporting_status = N'reported' AND r.headcount_text IS NULL)
                  OR (r.reporting_status = N'missing'  AND r.headcount_text IS NOT NULL) THEN N'status_mismatch'
            END AS reason_code,
            CASE
                WHEN r.campus_id IS NULL OR r.academic_year_text IS NULL OR r.reporting_status IS NULL THEN N'a required column is blank'
                WHEN r.key_count > 1 THEN N'campus_id + academic_year appears more than once in this file'
                WHEN r.parent_found = 0 THEN N'campus_id not found in core.campuses'
                WHEN r.academic_year IS NULL OR r.academic_year NOT BETWEEN 1990 AND 2100 THEN N'academic_year is not a valid year'
                WHEN r.reporting_status NOT IN (N'reported', N'missing') THEN N'reporting_status must be reported or missing'
                WHEN r.headcount_text IS NOT NULL AND (r.headcount IS NULL OR r.headcount < 0) THEN N'headcount is not a whole number >= 0'
                WHEN (r.reporting_status = N'reported' AND r.headcount_text IS NULL)
                  OR (r.reporting_status = N'missing'  AND r.headcount_text IS NOT NULL) THEN N'reporting_status does not agree with headcount'
            END AS detail) AS v;

        INSERT INTO meta.record_review_queue (source_id, batch_id, table_name, source_row_number, record_key, reason_code, detail)
        SELECT @source_id, @batch_id, N'core.campus_enrollment', source_row_number,
               CONCAT(campus_id, N'|', academic_year_text), reason_code, detail
        FROM #chk WHERE reason_code IS NOT NULL;

        MERGE core.campus_enrollment AS t
        USING (SELECT campus_id, academic_year, @measure AS measure, headcount, reporting_status
               FROM #chk WHERE reason_code IS NULL) AS s
           ON t.campus_id = s.campus_id AND t.academic_year = s.academic_year AND t.measure = s.measure
        WHEN MATCHED AND EXISTS (SELECT s.headcount, s.reporting_status
                                 EXCEPT
                                 SELECT t.headcount, t.reporting_status)
            THEN UPDATE SET headcount = s.headcount, reporting_status = s.reporting_status,
                            source_id = @source_id, batch_id = @batch_id
        WHEN NOT MATCHED BY TARGET
            THEN INSERT (campus_id, academic_year, measure, headcount, reporting_status, source_id, batch_id)
                 VALUES (s.campus_id, s.academic_year, s.measure, s.headcount, s.reporting_status, @source_id, @batch_id);

        DECLARE @received INT = (SELECT COUNT(*) FROM #chk),
                @loaded   INT = (SELECT COUNT(*) FROM #chk WHERE reason_code IS NULL),
                @unmatched INT = (SELECT COUNT(*) FROM #chk WHERE reason_code = N'orphan_parent');
        UPDATE meta.load_batch
           SET rows_received = @received, rows_loaded = @loaded, rows_unmatched = @unmatched,
               rows_excluded = @received - @loaded - @unmatched,
               status = CASE WHEN @received = @loaded THEN N'success' ELSE N'partial' END,
               finished_at = SYSUTCDATETIME()
         WHERE batch_id = @batch_id;

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        DECLARE @msg NVARCHAR(1000) = ERROR_MESSAGE();
        EXEC meta.usp_fail_batch @batch_id = @batch_id, @notes = @msg;
        THROW;
    END CATCH;

    SELECT batch_id, status, rows_received, rows_loaded, rows_excluded, rows_unmatched
    FROM meta.load_batch WHERE batch_id = @batch_id;
END;
GO
