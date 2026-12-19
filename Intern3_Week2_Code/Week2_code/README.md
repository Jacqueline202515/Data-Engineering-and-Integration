# Week 2 – SQL schema and staging jobs (Intern 3)

Swatcloud College Outreach Engine. Loads institutions, campuses, programs and campus enrollment
from the synthetic starter files into SQL Server, with a source register and a load log.

## Contents
- `sql/01_create_schemas.sql` – schemas `meta`, `stg`, `core`
- `sql/02_meta_tables.sql` – `meta.source`, `meta.load_batch`, `meta.record_review_queue`
- `sql/03_staging_tables.sql` – raw text copies of the four files
- `sql/04_core_tables.sql` – typed tables with keys and constraints; seeds the 8 disciplines
- `sql/05_meta_procedures.sql` – register a source, start a batch, fail a batch
- `sql/06_promote_procedures.sql` – validate a staging batch and MERGE it into core
- `staging/run_staging.py` – the staging job

All SQL scripts are safe to rerun.

## Requirements
- SQL Server 2016 SP1 or later, or Azure SQL Database, with an empty database (e.g. `SwatcloudOutreach`)
- Microsoft ODBC Driver 17 or 18 for SQL Server
- Python 3.9+ and `pip install pyodbc` (not needed for `--dry-run`)

## Run
```bash
# 1. Check the files and see the expected counts (no database needed)
python staging/run_staging.py --data-dir path/to/starter_csvs --retrieval-date YYYY-MM-DD --dry-run

# 2.Creating database
sqlcmd -S localhost\SQLEXPRESS -E -Q "CREATE DATABASE SwatcloudOutreach"

# 3. Set the connection string
export SWATCLOUD_SQL_CONN="DRIVER={ODBC Driver 17 or 18 for SQL Server};SERVER=localhost;DATABASE=SwatcloudOutreach;Trusted_Connection=yes;TrustServerCertificate=yes"
#   (PowerShell: $env:SWATCLOUD_SQL_CONN = "...")

# 4. First run: create the schema, then load
python staging/run_staging.py --data-dir path/to/starter_csvs --retrieval-date YYYY-MM-DD --init-schema

# Later runs: load only
python staging/run_staging.py --data-dir path/to/starter_csvs --retrieval-date YYYY-MM-DD
```
`--retrieval-date` is the date the files were received. `--measure` defaults to `annual_headcount`
(working assumption); use `--measure fall_headcount` if that is confirmed instead.

## Expected result on the starter data
| table | received | loaded | excluded | unmatched |
|---|---|---|---|---|
| institutions | 600 | 600 | 0 | 0 |
| campuses | 796 | 796 | 0 | 0 |
| programs | 3288 | 3288 | 0 | 0 |
| campus_enrollment | 2388 | 2388 | 0 | 0 |

The job prints the database counts next to these and flags any table that differs.

## Useful queries
```sql
SELECT * FROM meta.load_batch ORDER BY started_at DESC;          -- load log
SELECT * FROM meta.record_review_queue WHERE status = 'open';     -- rejected rows
SELECT * FROM meta.source;                                        -- source register
```
