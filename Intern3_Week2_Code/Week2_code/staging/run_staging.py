"""Swatcloud College Outreach Engine - Week 2 staging job (Intern 3).

Loads the four starter files for the Week 2 scope into SQL Server:
    institutions.csv -> stg.institutions      -> core.institutions
    campuses.csv     -> stg.campuses          -> core.campuses
    programs.csv     -> stg.programs          -> core.programs
    campus_enrollment.csv -> stg.campus_enrollment -> core.campus_enrollment
For each file it: checks the header, registers the source (with a SHA-256 checksum),
starts a load batch, copies the raw rows into staging, and calls the promote procedure,
which validates the rows, writes rejects to meta.record_review_queue and records the counts.

Usage
    python run_staging.py --data-dir ../data --retrieval-date 2026-12-01 --dry-run
    python run_staging.py --data-dir ../data --retrieval-date 2026-12-01 --init-schema
    python run_staging.py --data-dir ../data --retrieval-date 2026-12-01

Connection string: environment variable SWATCLOUD_SQL_CONN, or --conn. Example:
    DRIVER={ODBC Driver 18 for SQL Server};SERVER=localhost;DATABASE=SwatcloudOutreach;
    Trusted_Connection=yes;TrustServerCertificate=yes
"""
import argparse
import csv
import datetime as dt
import hashlib
import os
import re
import subprocess
import sys
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
SQL_DIR = HERE.parent / "sql"
MAX_LEN = 400  # staging column width

COMMON = dict(publisher="Herzing College Toronto", is_synthetic=1, owner_intern="Intern 3",
              coverage_notes="Synthetic practice data; all records are fictional.")

# Load order matters: parents before children.
JOBS = [
    dict(key="institutions", file="institutions.csv", source_id="SRC-SYN-INSTITUTIONS",
         source_name="institutions.csv (synthetic starter data)", category="directory", reporting_year=None,
         stg="stg.institutions", proc="core.usp_promote_institutions",
         columns=["institution_id", "institution_name", "country", "institution_type",
                  "primary_region", "primary_city", "split_group"]),
    dict(key="campuses", file="campuses.csv", source_id="SRC-SYN-CAMPUSES",
         source_name="campuses.csv (synthetic starter data)", category="directory", reporting_year=None,
         stg="stg.campuses", proc="core.usp_promote_campuses",
         columns=["campus_id", "institution_id", "region", "city"]),
    dict(key="programs", file="programs.csv", source_id="SRC-SYN-PROGRAMS",
         source_name="programs.csv (synthetic starter data)", category="program", reporting_year=None,
         stg="stg.programs", proc="core.usp_promote_programs",
         columns=["campus_id", "program_id", "discipline", "credential", "wil_flag"]),
    dict(key="campus_enrollment", file="campus_enrollment.csv", source_id="SRC-SYN-CAMPUS-ENROLLMENT",
         source_name="campus_enrollment.csv (synthetic starter data)", category="enrollment", reporting_year="2023-2025",
         stg="stg.campus_enrollment", proc="core.usp_promote_campus_enrollment",
         columns=["campus_id", "academic_year", "headcount", "reporting_status"]),
]

DISCIPLINES = {"Arts", "Business", "Computing", "Education", "Engineering", "Health", "Science", "Trades"}


# ---------------------------------------------------------------- file handling
def read_file(path, expected_cols):
    """Return (rows, sha256). Each row is (source_row_number, [values]). Fails on a wrong header."""
    raw = path.read_bytes()
    sha = hashlib.sha256(raw).hexdigest()
    text = raw.decode("utf-8-sig")
    reader = csv.reader(text.splitlines())
    header = [h.strip() for h in next(reader)]
    if header != expected_cols:
        raise ValueError(f"{path.name}: header {header} does not match expected {expected_cols}")
    rows = []
    for n, values in enumerate(reader, start=2):          # line 1 is the header
        if not any(v.strip() for v in values):
            continue                                       # skip fully blank lines
        if len(values) != len(expected_cols):
            raise ValueError(f"{path.name} line {n}: expected {len(expected_cols)} values, found {len(values)}")
        long = [c for c, v in zip(expected_cols, values) if len(v) > MAX_LEN]
        if long:
            raise ValueError(f"{path.name} line {n}: value longer than {MAX_LEN} characters in {long}")
        rows.append((n, values))
    return rows, sha


def code_version():
    try:
        return subprocess.check_output(["git", "rev-parse", "--short", "HEAD"], cwd=HERE,
                                       stderr=subprocess.DEVNULL, text=True).strip()
    except Exception:
        return "unversioned"


# ---------------------------------------------------------------- dry run (no database)
def preflight(data, measure):
    """Apply the same rules as the promote procedures to the files, in load order.
    Returns {key: Counter of reason codes ('' = loaded)}."""
    clean = lambda v: v.strip() or None
    out, inst_ok, camp_ok = {}, set(), set()

    rows = [[clean(v) for v in r] for _, r in data["institutions"]]
    keys = Counter(r[0] for r in rows)
    c = Counter()
    for iid, name, country, itype, region, city, _split in rows:
        if None in (iid, name, country, itype, region, city): reason = "missing_required"
        elif keys[iid] > 1: reason = "duplicate_key"
        elif country not in ("US", "CA") or itype not in ("university", "public_college", "private_career_college"): reason = "invalid_value"
        elif len(iid) > 20 or len(name) > 200 or len(region) > 10 or len(city) > 100: reason = "invalid_value"
        else: reason = ""; inst_ok.add(iid)
        c[reason] += 1
    out["institutions"] = c

    rows = [[clean(v) for v in r] for _, r in data["campuses"]]
    keys = Counter(r[0] for r in rows)
    c = Counter()
    for cid, iid, region, city in rows:
        if None in (cid, iid, region, city): reason = "missing_required"
        elif keys[cid] > 1: reason = "duplicate_key"
        elif iid not in inst_ok: reason = "orphan_parent"
        elif len(cid) > 30 or len(region) > 10 or len(city) > 100: reason = "invalid_value"
        else: reason = ""; camp_ok.add(cid)
        c[reason] += 1
    out["campuses"] = c

    rows = [[clean(v) for v in r] for _, r in data["programs"]]
    keys = Counter(r[1] for r in rows)
    c = Counter()
    for cid, pid, disc, cred, wil in rows:
        if None in (cid, pid, disc, cred, wil): reason = "missing_required"
        elif keys[pid] > 1: reason = "duplicate_key"
        elif cid not in camp_ok: reason = "orphan_parent"
        elif disc not in DISCIPLINES or cred not in ("Certificate", "Diploma", "Degree") or wil not in ("0", "1") or len(pid) > 40:
            reason = "invalid_value"
        else: reason = ""
        c[reason] += 1
    out["programs"] = c

    rows = [[clean(v) for v in r] for _, r in data["campus_enrollment"]]
    keys = Counter((r[0], r[1]) for r in rows)
    c = Counter()
    for cid, year, hc, status in rows:
        y = int(year) if year and re.fullmatch(r"[+-]?\d+", year) else None
        h = int(hc) if hc and re.fullmatch(r"[+-]?\d+", hc) else None
        if None in (cid, year, status): reason = "missing_required"
        elif keys[(cid, year)] > 1: reason = "duplicate_key"
        elif cid not in camp_ok: reason = "orphan_parent"
        elif y is None or not 1990 <= y <= 2100: reason = "invalid_value"
        elif status not in ("reported", "missing"): reason = "invalid_value"
        elif hc is not None and (h is None or h < 0): reason = "invalid_value"
        elif (status == "reported" and hc is None) or (status == "missing" and hc is not None): reason = "status_mismatch"
        else: reason = ""
        c[reason] += 1
    out["campus_enrollment"] = c
    return out


def summarize(counter):
    received = sum(counter.values())
    loaded = counter.get("", 0)
    unmatched = counter.get("orphan_parent", 0)
    return received, loaded, received - loaded - unmatched, unmatched


# ---------------------------------------------------------------- database
def connect(conn_str):
    import pyodbc  # imported here so --dry-run works without an ODBC driver
    conn = pyodbc.connect(conn_str, autocommit=True)
    return conn


def run_sql_files(conn):
    cur = conn.cursor()
    for f in sorted(SQL_DIR.glob("*.sql")):
        batches = re.split(r"^\s*GO\s*$", f.read_text(encoding="utf-8"), flags=re.MULTILINE | re.IGNORECASE)
        for b in batches:
            if b.strip():
                cur.execute(b)
        print(f"  ran {f.name}")


def load_one(conn, job, rows, sha, retrieval_date, version, measure):
    cur = conn.cursor()
    cur.execute("EXEC meta.usp_register_source @source_id=?, @source_name=?, @publisher=?, @source_category=?, "
                "@is_synthetic=?, @retrieval_date=?, @owner_intern=?, @file_checksum=?, @reporting_year=?, "
                "@coverage_notes=?",
                job["source_id"], job["source_name"], COMMON["publisher"], job["category"], COMMON["is_synthetic"],
                retrieval_date, COMMON["owner_intern"], sha, job["reporting_year"], COMMON["coverage_notes"])
    cur.execute("SET NOCOUNT ON; DECLARE @b NVARCHAR(30); "
                "EXEC meta.usp_start_batch @source_id=?, @code_version=?, @batch_id=@b OUTPUT; SELECT @b;",
                job["source_id"], version)
    batch_id = cur.fetchone()[0]
    try:
        cols = ", ".join(["batch_id", "source_row_number"] + job["columns"])
        marks = ", ".join(["?"] * (len(job["columns"]) + 2))
        conn.autocommit = False
        cur.execute(f"DELETE FROM {job['stg']};")
        cur.fast_executemany = True
        cur.executemany(f"INSERT INTO {job['stg']} ({cols}) VALUES ({marks})",
                        [[batch_id, n] + [v if v.strip() else None for v in vals] for n, vals in rows])
        conn.commit()
        conn.autocommit = True
    except Exception as e:
        conn.rollback(); conn.autocommit = True
        cur.execute("EXEC meta.usp_fail_batch @batch_id=?, @notes=?", batch_id, f"staging insert failed: {e}"[:1000])
        raise
    if job["key"] == "campus_enrollment":
        cur.execute(f"EXEC {job['proc']} @batch_id=?, @measure=?", batch_id, measure)
    else:
        cur.execute(f"EXEC {job['proc']} @batch_id=?", batch_id)
    return cur.fetchone()   # batch_id, status, received, loaded, excluded, unmatched


# ---------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser(description="Week 2 staging job")
    ap.add_argument("--data-dir", required=True, help="folder holding the starter CSV files")
    ap.add_argument("--retrieval-date", required=True, help="date the files were received, YYYY-MM-DD")
    ap.add_argument("--measure", default="annual_headcount", choices=["annual_headcount", "fall_headcount"],
                    help="enrollment measure (default annual_headcount: working assumption)")
    ap.add_argument("--conn", default=os.environ.get("SWATCLOUD_SQL_CONN"), help="ODBC connection string")
    ap.add_argument("--init-schema", action="store_true", help="run sql/*.sql before loading")
    ap.add_argument("--dry-run", action="store_true", help="check the files and show expected counts; no database")
    a = ap.parse_args()

    retrieval_date = dt.date.fromisoformat(a.retrieval_date)
    data_dir = Path(a.data_dir)
    files = {}
    print("Reading files")
    for job in JOBS:
        rows, sha = read_file(data_dir / job["file"], job["columns"])
        files[job["key"]] = (rows, sha)
        print(f"  {job['file']:<24} {len(rows):>5} rows  sha256 {sha[:12]}...")

    expected = preflight({k: v[0] for k, v in files.items()}, a.measure)
    print("\nExpected results (same rules as the promote procedures)")
    print(f"  {'table':<20}{'received':>9}{'loaded':>8}{'excluded':>10}{'unmatched':>11}  reasons")
    for job in JOBS:
        r, l, e, u = summarize(expected[job["key"]])
        reasons = {k: v for k, v in expected[job["key"]].items() if k}
        print(f"  {job['key']:<20}{r:>9}{l:>8}{e:>10}{u:>11}  {reasons or '-'}")
    if a.dry_run:
        return 0

    if not a.conn:
        sys.exit("No connection string. Set SWATCLOUD_SQL_CONN or pass --conn.")
    conn = connect(a.conn)
    if a.init_schema:
        print("\nCreating schema")
        run_sql_files(conn)
    version = code_version()
    print(f"\nLoading (code version {version}, measure {a.measure}, retrieval date {retrieval_date})")
    mismatches = 0
    for job in JOBS:
        rows, sha = files[job["key"]]
        res = load_one(conn, job, rows, sha, retrieval_date, version, a.measure)
        got = tuple(res[2:6])
        exp = summarize(expected[job["key"]])
        flag = "" if got == exp else "   <-- differs from expected"
        mismatches += bool(flag)
        print(f"  {job['key']:<20} {res[0]}  {res[1]:<8} received {got[0]}, loaded {got[1]}, "
              f"excluded {got[2]}, unmatched {got[3]}{flag}")
    print("\nDone." if not mismatches else f"\nDone, with {mismatches} table(s) differing from the dry run.")
    return 1 if mismatches else 0


if __name__ == "__main__":
    sys.exit(main())
