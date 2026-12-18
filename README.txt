SWATCLOUD COLLEGE OUTREACH ENGINE
Synthetic starter data for Herzing College Toronto

Every institution, enrollment, program, excerpt, and outreach outcome is fictional. City and region names are real geographic labels used for practice. Do not contact institutions named in the files or use results as market estimates. Synthetic benchmark scores do not establish real-world performance.

Start with institutions.csv (one row per institution). Join campuses on institution_id, then campus_enrollment and programs on campus_id. Enrollment is campus-level headcount by academic year, with blank headcounts for missing values. Campus region and city determine geographic rollups. Treat country + region + city as the city key. Count distinct institutions separately from campuses. A multicity institution can count in each city where it operates, so recompute distinct IDs for regional totals. Do not join raw programs to enrollment before summing. Aggregate each to its required grain first.

programs.csv contains campus program offerings. wil_flag is 1 when a simulated work-integrated learning component exists. Count distinct disciplines for institution breadth. evidence.csv has two short, simulated institutional report excerpts per college. The blank pain_point_label in the score set is intentional. The excerpts reuse synthetic templates, so test generalization on new, independently reviewed public excerpts before citing text-model accuracy.

model_features.csv includes a point-in-time feature snapshot for outreach scoring. headcount_2024_observed sums available campus headcounts and is blank when none are reported. Compare enrollment_campuses_reporting with campus_count to detect partial coverage. wil_program_share is the share of campus program rows with wil_flag=1. Rebuild these features from the raw tables as a first exercise. Use the fixed institution-level split_group, fit only on train, tune on validation and evaluate on test. Score unlabeled institutions separately. Split excerpts using the same institution groups. Exclude institution IDs, split labels and later-year data from model features.

outreach_history.csv contains simulated prior campaign outcomes. positive_response is 1 for a positive reply within 30 days and 0 otherwise. It covers train, validation and test only. The outcomes are stochastic and are intentionally associated with some pre-outreach metrics for modeling practice. Compare a simple ranking baseline with logistic regression and a tree model using PR-AUC and precision at 20.

regional_labor_market.csv contains simulated regional occupation outlooks. Join it to distinct institution disciplines using country, region and discipline. Treat projections as regional context, not college placement outcomes.

expected_2024_city_rollups.csv provides a QA fixture. observed_headcount sums reported records only. campuses_reporting is the numerator for coverage, and campus_count is its denominator. Do not treat the sum as complete when reporting coverage is partial.

Suggested production replacements are NCES IPEDS and additional U.S. registries, Canadian institution and provincial registries, Statistics Canada PSIS, published college reports, public labor market data and authorized Swatcloud CRM outcomes. Preserve source IDs, dates, definitions and coverage when connecting production data.

Row counts (excluding headers)
institutions.csv: 600
campuses.csv: 796
campus_enrollment.csv: 2388
programs.csv: 3288
evidence.csv: 1200
outreach_history.csv: 520
model_features.csv: 600
expected_2024_city_rollups.csv: 24
regional_labor_market.csv: 96
