-- pg_cpu_benchmark.sql
--
-- Calibrates single-core CPU speed for the kind of work BACKLINK-MANAGER's Postgres does
-- (regex, jsonb parsing, plain row counting). Self-contained: everything is generated, no
-- tables from the app are needed, so it runs on any Postgres >= 12.
--
-- Part 1 is read-only (no objects created). Part 2 (parallel scaling) is optional, creates a
-- scratch schema `bench_tmp` with one table and drops it again; enable it with  -v full=1
--
--   Part 1 only:  psql -X -d postgres -f pg_cpu_benchmark.sql | grep -E "^---|Execution Time"
--   With Part 2:  psql -X -d postgres -v full=1 -f pg_cpu_benchmark.sql | grep -E "^---|^workers|Execution Time|Workers Launched"
--
-- Each test runs 3 times: compare the MINIMUM of the three (the first run can be cold).
-- Lower is faster. JIT and parallelism are forced off in Part 1 so it is a pure single-core test.
--
-- REFERENCE NUMBERS (min of 3, "Execution Time", ms), measured 2026-12-18 with this exact script:
--
--   test                                       Apple M5 Pro (PG 18.6)   Cloud SQL staging (PG 18.7)   staging / M5
--   A  count 5M generated rows                    260                     1,029                        4.0x
--   B  regex + concat, 2M strings                 418                     1,605                        3.8x
--   C  top-country jsonb expr, 40k rows            93                       487                        5.2x
--
--   Ryzen 9 9950X3D:                              A ____   B ____   C ____      (fill in, then compute ratios)
--
--   Part 2 (parallel scan of 600k synthetic rows, min of 2, ms):
--     workers   0      1      2      4      8     <- max_parallel_workers_per_gather
--     M5 Pro  4,344  2,317  1,558    946    634   (15 cores; 8 requested -> 7 launched)
--     staging  not run here (it creates a table). On a different table staging stopped scaling at
--              ~2.2x with 2 workers, i.e. ~2 usable vCPUs. Your desktop has 16 cores / 32 threads.
--
-- Read it as a ratio: (your time) / (M5 Pro time). Staging came out ~3.8-5.2x slower than the
-- M5 Pro per core. Put the Ryzen 9 9950X3D's numbers in the blank row above. Tests A-C only
-- measure single-core speed; Part 2 shows how many cores actually help.

\set ON_ERROR_STOP on
\pset pager off
SELECT 'server: ' || version() AS info;
SET jit = off;
SET max_parallel_workers_per_gather = 0;

\echo '--- A: pure CPU, count 5M generated rows'
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM generate_series(1,5000000);
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM generate_series(1,5000000);
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM generate_series(1,5000000);

\echo '--- B: regex match + string concat on 2M generated strings'
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM generate_series(1,2000000) g WHERE (g::text || '.5') ~ '^[0-9]+(\.[0-9]+)?$';
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM generate_series(1,2000000) g WHERE (g::text || '.5') ~ '^[0-9]+(\.[0-9]+)?$';
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM generate_series(1,2000000) g WHERE (g::text || '.5') ~ '^[0-9]+(\.[0-9]+)?$';

\echo '--- C: the Sites "top country" expression (jsonb_each_text + regex + numeric sort) on 40k generated rows, 4 countries each'
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF)
SELECT count(top) FROM (
  SELECT (SELECT UPPER(t.key) FROM jsonb_each_text(s.j) AS t(key, value)
          WHERE t.value ~ '^[0-9]+(\.[0-9]+)?$' ORDER BY t.value::numeric DESC, t.key LIMIT 1) AS top
  FROM (SELECT jsonb_build_object('US', g * 3, 'GB', g * 2, 'DE', g, 'FR', g / 2) AS j FROM generate_series(1,40000) g) s
) x;
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF)
SELECT count(top) FROM (
  SELECT (SELECT UPPER(t.key) FROM jsonb_each_text(s.j) AS t(key, value)
          WHERE t.value ~ '^[0-9]+(\.[0-9]+)?$' ORDER BY t.value::numeric DESC, t.key LIMIT 1) AS top
  FROM (SELECT jsonb_build_object('US', g * 3, 'GB', g * 2, 'DE', g, 'FR', g / 2) AS j FROM generate_series(1,40000) g) s
) x;
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF)
SELECT count(top) FROM (
  SELECT (SELECT UPPER(t.key) FROM jsonb_each_text(s.j) AS t(key, value)
          WHERE t.value ~ '^[0-9]+(\.[0-9]+)?$' ORDER BY t.value::numeric DESC, t.key LIMIT 1) AS top
  FROM (SELECT jsonb_build_object('US', g * 3, 'GB', g * 2, 'DE', g, 'FR', g / 2) AS j FROM generate_series(1,40000) g) s
) x;

\if :{?full}
\echo '--- Part 2: parallel scaling (creates and drops schema bench_tmp)'
CREATE SCHEMA bench_tmp;
CREATE TABLE bench_tmp.domains AS
  SELECT g AS id, 'https://www.site-' || md5(g::text) || '.example/path' || (g % 97) AS domain FROM generate_series(1, 600000) g;
ANALYZE bench_tmp.domains;
SET parallel_setup_cost = 0;
SET parallel_tuple_cost = 0;
SET min_parallel_table_scan_size = 0;

\echo 'workers=0 (single core)'
SET max_parallel_workers_per_gather = 0;
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM bench_tmp.domains WHERE regexp_replace(regexp_replace(lower(domain),'[aeiou]','','g'),'[^a-z]','','g') ~ 'zzz';
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM bench_tmp.domains WHERE regexp_replace(regexp_replace(lower(domain),'[aeiou]','','g'),'[^a-z]','','g') ~ 'zzz';
\echo 'workers=1'
SET max_parallel_workers_per_gather = 1;
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM bench_tmp.domains WHERE regexp_replace(regexp_replace(lower(domain),'[aeiou]','','g'),'[^a-z]','','g') ~ 'zzz';
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM bench_tmp.domains WHERE regexp_replace(regexp_replace(lower(domain),'[aeiou]','','g'),'[^a-z]','','g') ~ 'zzz';
\echo 'workers=2'
SET max_parallel_workers_per_gather = 2;
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM bench_tmp.domains WHERE regexp_replace(regexp_replace(lower(domain),'[aeiou]','','g'),'[^a-z]','','g') ~ 'zzz';
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM bench_tmp.domains WHERE regexp_replace(regexp_replace(lower(domain),'[aeiou]','','g'),'[^a-z]','','g') ~ 'zzz';
\echo 'workers=4'
SET max_parallel_workers_per_gather = 4;
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM bench_tmp.domains WHERE regexp_replace(regexp_replace(lower(domain),'[aeiou]','','g'),'[^a-z]','','g') ~ 'zzz';
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM bench_tmp.domains WHERE regexp_replace(regexp_replace(lower(domain),'[aeiou]','','g'),'[^a-z]','','g') ~ 'zzz';
\echo 'workers=8'
SET max_parallel_workers_per_gather = 8;
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM bench_tmp.domains WHERE regexp_replace(regexp_replace(lower(domain),'[aeiou]','','g'),'[^a-z]','','g') ~ 'zzz';
EXPLAIN (ANALYZE, TIMING OFF, COSTS OFF) SELECT count(*) FROM bench_tmp.domains WHERE regexp_replace(regexp_replace(lower(domain),'[aeiou]','','g'),'[^a-z]','','g') ~ 'zzz';
DROP SCHEMA bench_tmp CASCADE;
\echo '(bench_tmp dropped)'
\else
\echo '--- Part 2 skipped (run with -v full=1 to include the parallel-scaling test)'
\endif
