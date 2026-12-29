-- Regression suite for migration 060 (message retention scheduled with
-- pg_cron).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 060
-- twice (it is idempotent), checks the job and who can reach pg_cron, then
-- executes the job's own command on fixtures and checks what it deletes and
-- what it keeps. Whatever else has expired in the database is deleted inside
-- the transaction too, and restored by the rollback.
--
-- pg_cron only starts committed jobs, so this suite can't show that the
-- scheduler fires. After applying 060, look at cron.job_run_details.
--
-- Local stack:
--
--   docker cp supabase/migrations/060_message_retention_schedule.sql supabase_db_protocode-chat:/tmp/060.sql
--   docker cp supabase/tests/060_message_retention_schedule.sql      supabase_db_protocode-chat:/tmp/t060.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t060.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where 060 is already applied,
-- drop the two \i lines. Anywhere other than a local stack, run it only as a
-- rolled-back dry run.
--
-- Requires a database at 059 or later with at least one channel and one
-- profile.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

-- ── Before 060: what must not change ───────────────────────────────────────
CREATE TEMP TABLE fn0 AS
  SELECT p.provolatile, p.prorettype, p.proconfig, p.prosecdef, p.proowner, p.proacl::text AS acl
  FROM pg_proc p WHERE p.oid = 'public.cleanup_expired_messages()'::regprocedure;

\i /tmp/060.sql
\i /tmp/060.sql

CREATE TABLE pg_temp.results (name text, ok boolean);
-- check: the boolean expression must be true.
CREATE FUNCTION pg_temp.check(name text, expr text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r boolean;
BEGIN
  EXECUTE 'SELECT (' || expr || ')' INTO r;
  INSERT INTO pg_temp.results VALUES (name, coalesce(r, false));
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE '% failed: %', name, SQLERRM;
  INSERT INTO pg_temp.results VALUES (name, false);
END $$;

-- ── The job ─────────────────────────────────────────────────────────────────
SELECT NULL FROM pg_temp.check('exactly one job runs the cleanup, after applying twice',
  $q$(SELECT count(*) = 1 FROM cron.job WHERE command ILIKE '%cleanup_expired_messages%')$q$);
SELECT NULL FROM pg_temp.check('the job is active, nightly at 02:00, as postgres in this database', $q$EXISTS (
  SELECT 1 FROM cron.job WHERE jobname = 'cleanup-expired-messages' AND active AND schedule = '0 2 * * *'
    AND command = 'SELECT public.cleanup_expired_messages()' AND username = 'postgres' AND database = current_database())$q$);
SELECT NULL FROM pg_temp.check('pg_cron reads the schedule as UTC', $q$current_setting('cron.timezone') IN ('GMT', 'UTC')$q$);
SELECT NULL FROM pg_temp.check('pg_cron schedules jobs in this database', $q$current_setting('cron.database_name') = current_database()$q$);
SELECT NULL FROM pg_temp.check('cleanup_expired_messages: settings, result type, owner and grants unchanged', $q$EXISTS (
  SELECT 1 FROM pg_proc p JOIN pg_temp.fn0 f ON p.provolatile = f.provolatile AND p.prorettype = f.prorettype AND p.proconfig IS NOT DISTINCT FROM f.proconfig
    AND p.prosecdef = f.prosecdef AND p.proowner = f.proowner AND p.proacl::text IS NOT DISTINCT FROM f.acl
  WHERE p.oid = 'public.cleanup_expired_messages()'::regprocedure)$q$);

-- ── Who can reach it ────────────────────────────────────────────────────────
SELECT NULL FROM (VALUES ('anon'), ('authenticated'), ('service_role')) AS r(role),
  LATERAL pg_temp.check(format('%s has no USAGE on schema cron', role), format($q$NOT has_schema_privilege(%L, 'cron', 'USAGE')$q$, role)) c;
SELECT NULL FROM (VALUES ('anon'), ('authenticated')) AS r(role),
  LATERAL pg_temp.check(format('%s cannot run cleanup_expired_messages', role),
    format($q$NOT has_function_privilege(%L, 'public.cleanup_expired_messages()', 'EXECUTE')$q$, role)) c;

-- ── Fixtures (as postgres, all rolled back) ────────────────────────────────
SELECT NULL FROM set_config('t.p', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.c', coalesce((SELECT id::text FROM channels ORDER BY id LIMIT 1), ''), true);
DO $$
BEGIN
  IF current_setting('t.p') = '' OR current_setting('t.c') = '' THEN
    RAISE EXCEPTION 'fixtures: need a profile and a channel';
  END IF;
END $$;

-- m1 expired; m2 expired and pinned; m3 expires later; m4 never expires;
-- m5 replies to m1 and expires later; m6 takes the column default; m7 expired,
-- but a forum post was made from it.
INSERT INTO messages (id, channel_id, author_id, content, is_pinned, expires_at, reply_to_id)
SELECT ('00000000-0000-0000-0000-00000223a00' || v.n)::uuid, current_setting('t.c')::uuid, current_setting('t.p')::uuid,
       'fixture-060', v.pinned, v.exp, v.reply::uuid
FROM (VALUES
  (1, false, now() - interval '1 second', NULL),
  (2, true,  now() - interval '10 days',  NULL),
  (3, false, now() + interval '1 minute', NULL),
  (4, false, NULL,                        NULL),
  (5, false, now() + interval '1 day',    '00000000-0000-0000-0000-00000223a001'),
  (7, false, now() - interval '1 second', NULL)
) AS v(n, pinned, exp, reply);
INSERT INTO messages (id, channel_id, author_id, content)
  VALUES ('00000000-0000-0000-0000-00000223a006', current_setting('t.c')::uuid, current_setting('t.p')::uuid, 'fixture-060');
INSERT INTO reactions (message_id, user_id, emoji) VALUES
  ('00000000-0000-0000-0000-00000223a001', current_setting('t.p')::uuid, 'x'),
  ('00000000-0000-0000-0000-00000223a003', current_setting('t.p')::uuid, 'x');
INSERT INTO message_attachments (message_id, storage_path, file_name, file_size, mime_type) VALUES
  ('00000000-0000-0000-0000-00000223a001', 't/060-1', 'f', 1, 'text/plain'),
  ('00000000-0000-0000-0000-00000223a003', 't/060-3', 'f', 1, 'text/plain');
-- A forum post made from m7.
INSERT INTO forum_posts (id, space_id, source_message_id, type, title, created_by)
  SELECT '00000000-0000-0000-0000-00000223b001', c.server_id, '00000000-0000-0000-0000-00000223a007', 'thread', 'fixture-060',
         current_setting('t.p')::uuid
  FROM channels c WHERE c.id = current_setting('t.c')::uuid;
-- d1 expired; d2 expires later; d3 never expires; d4 takes the column default.
INSERT INTO direct_message_groups (id) VALUES ('00000000-0000-0000-0000-00000223c001');
INSERT INTO direct_messages (id, dm_group_id, author_id, content, expires_at) VALUES
  ('00000000-0000-0000-0000-00000223d001', '00000000-0000-0000-0000-00000223c001', current_setting('t.p')::uuid, 'f', now() - interval '1 second'),
  ('00000000-0000-0000-0000-00000223d002', '00000000-0000-0000-0000-00000223c001', current_setting('t.p')::uuid, 'f', now() + interval '1 minute'),
  ('00000000-0000-0000-0000-00000223d003', '00000000-0000-0000-0000-00000223c001', current_setting('t.p')::uuid, 'f', NULL);
INSERT INTO direct_messages (id, dm_group_id, author_id, content) VALUES
  ('00000000-0000-0000-0000-00000223d004', '00000000-0000-0000-0000-00000223c001', current_setting('t.p')::uuid, 'f');

SELECT NULL FROM pg_temp.check('a new channel message expires after 3 days, a new DM after 6 months', $q$
  (SELECT expires_at = now() + interval '3 days' FROM messages WHERE id = '00000000-0000-0000-0000-00000223a006')
  AND (SELECT expires_at = now() + interval '6 months' FROM direct_messages WHERE id = '00000000-0000-0000-0000-00000223d004')$q$);

-- What must survive: every row that is not expired and every message with a
-- forum post, fixtures or not.
CREATE TEMP TABLE keep_m AS SELECT id FROM messages WHERE expires_at IS NULL OR expires_at > now()
  OR id IN (SELECT source_message_id FROM forum_posts);
CREATE TEMP TABLE keep_d AS SELECT id FROM direct_messages WHERE expires_at IS NULL OR expires_at > now();
CREATE TEMP TABLE gone AS SELECT
  (SELECT count(*) FROM messages WHERE id NOT IN (SELECT id FROM pg_temp.keep_m)) AS m,
  (SELECT count(*) FROM direct_messages WHERE expires_at <= now()) AS d;

-- ── Run the job's own command ───────────────────────────────────────────────
CREATE TEMP TABLE ran (r jsonb);
DO $$
DECLARE r jsonb;
BEGIN
  EXECUTE (SELECT command FROM cron.job WHERE jobname = 'cleanup-expired-messages') INTO r;
  INSERT INTO pg_temp.ran VALUES (r);
END $$;

SELECT NULL FROM pg_temp.check('it reports the number of deleted messages and DMs', $q$
  (SELECT (r->>'messages_deleted')::int = g.m AND (r->>'dm_messages_deleted')::int = g.d AND g.m >= 2 AND g.d >= 1
   FROM pg_temp.ran, pg_temp.gone g)$q$);
SELECT NULL FROM pg_temp.check('no expired message or DM is left, forum post sources aside', $q$
  NOT EXISTS (SELECT 1 FROM messages WHERE expires_at <= now() AND id NOT IN (SELECT id FROM pg_temp.keep_m)) AND NOT EXISTS (SELECT 1 FROM direct_messages WHERE expires_at <= now())$q$);
SELECT NULL FROM pg_temp.check('every unexpired message and every forum post source is kept', $q$
  NOT EXISTS (SELECT id FROM pg_temp.keep_m EXCEPT SELECT id FROM messages)
  AND (SELECT count(*) = 5 FROM messages WHERE content = 'fixture-060')$q$);
SELECT NULL FROM pg_temp.check('every unexpired DM is kept', $q$
  NOT EXISTS (SELECT id FROM pg_temp.keep_d EXCEPT SELECT id FROM direct_messages)
  AND (SELECT count(*) = 3 FROM direct_messages WHERE dm_group_id = '00000000-0000-0000-0000-00000223c001')$q$);
SELECT NULL FROM pg_temp.check('a reply to an expired message is kept, without its reference', $q$
  (SELECT reply_to_id IS NULL FROM messages WHERE id = '00000000-0000-0000-0000-00000223a005')$q$);
SELECT NULL FROM pg_temp.check('a forum post keeps the expired message it was made from', $q$
  (SELECT source_message_id = '00000000-0000-0000-0000-00000223a007' FROM forum_posts WHERE id = '00000000-0000-0000-0000-00000223b001')$q$);
SELECT NULL FROM pg_temp.check('reactions go with their message only', $q$
  (SELECT array_agg(message_id::text) = ARRAY['00000000-0000-0000-0000-00000223a003'] FROM reactions
   WHERE message_id::text LIKE '00000000-0000-0000-0000-00000223a00%')$q$);
SELECT NULL FROM pg_temp.check('attachment rows go with their message only', $q$
  (SELECT array_agg(storage_path) = ARRAY['t/060-3'] FROM message_attachments WHERE storage_path LIKE 't/060-%')$q$);

SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END)
FROM pg_temp.results;
ROLLBACK;
