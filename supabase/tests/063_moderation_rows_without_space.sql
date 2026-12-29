-- Regression suite for migration 063 (reports and audit log entries without a
-- space).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 063
-- twice (it is idempotent), then reads and updates fixtures as real `anon` /
-- `authenticated` users (forged request.jwt.claims).
--
-- Local stack:
--
--   docker cp supabase/migrations/063_moderation_rows_without_space.sql supabase_db_protocode-chat:/tmp/063.sql
--   docker cp supabase/tests/063_moderation_rows_without_space.sql      supabase_db_protocode-chat:/tmp/t063.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t063.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where 063 is already applied,
-- drop the two \i lines. Anywhere other than a local stack, run it only as a
-- rolled-back dry run.
--
-- Requires a database at 061 or later with at least three profiles.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

\i /tmp/063.sql
\i /tmp/063.sql

-- ── Fixtures (as postgres, all rolled back) ────────────────────────────────
-- O: the community owner, without a role in space 1. M: moderator of space 1
-- through a role. R: a third profile, reporter of everything. Space 2 is
-- deleted below, which clears server_id on its rows.
SELECT NULL FROM set_config('t.o', coalesce((SELECT owner_id::text FROM community_settings), (SELECT id::text FROM profiles ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.m', coalesce((SELECT id::text FROM profiles WHERE id::text <> current_setting('t.o') ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.r', coalesce((SELECT id::text FROM profiles WHERE id::text NOT IN (current_setting('t.o'), current_setting('t.m')) ORDER BY created_at, id LIMIT 1), ''), true);
DO $$
BEGIN
  IF current_setting('t.o') = '' OR current_setting('t.m') = '' OR current_setting('t.r') = '' THEN
    RAISE EXCEPTION 'fixtures: need three profiles';
  END IF;
END $$;
UPDATE community_settings SET owner_id = current_setting('t.o')::uuid;
INSERT INTO servers (id, name, owner_id) VALUES
  ('00000000-0000-0000-0000-00000225a001', 'fixture-063', current_setting('t.r')::uuid),
  ('00000000-0000-0000-0000-00000225a002', 'fixture-063', current_setting('t.r')::uuid);
INSERT INTO roles (id, server_id, name, permissions) VALUES
  ('00000000-0000-0000-0000-00000225b001', '00000000-0000-0000-0000-00000225a001', 'Mod', 1048576 | 8);
-- Since 068 a role counts for members only.
INSERT INTO members (server_id, user_id, role) VALUES ('00000000-0000-0000-0000-00000225a001', current_setting('t.m')::uuid, 'member');
INSERT INTO user_roles (user_id, role_id) VALUES (current_setting('t.m')::uuid, '00000000-0000-0000-0000-00000225b001');
INSERT INTO reports (id, reporter_id, reported_type, reported_id, server_id, category)
SELECT ('00000000-0000-0000-0000-00000225c00' || n)::uuid, current_setting('t.r')::uuid, 'user', 'x',
       ('00000000-0000-0000-0000-00000225a00' || n)::uuid, 'other' FROM generate_series(1, 2) n;
INSERT INTO audit_log (id, actor_id, action, target_type, target_id, server_id)
SELECT ('00000000-0000-0000-0000-00000225d00' || n)::uuid, current_setting('t.r')::uuid, 'member.kick', 'member', 'x',
       ('00000000-0000-0000-0000-00000225a00' || n)::uuid FROM generate_series(1, 2) n;
DELETE FROM servers WHERE id = '00000000-0000-0000-0000-00000225a002';

CREATE TABLE pg_temp.results (name text, ok boolean);
INSERT INTO pg_temp.results SELECT 'deleting a space keeps its rows without server_id',
  (SELECT server_id IS NULL FROM reports WHERE id = '00000000-0000-0000-0000-00000225c002')
  AND (SELECT server_id IS NULL FROM audit_log WHERE id = '00000000-0000-0000-0000-00000225d002');

-- sees: the fixture rows (their last digit) that a statement returns for
-- somebody. UPDATE ... RETURNING shows which rows they may update.
CREATE FUNCTION pg_temp.sees(name text, r text, uid text, stmt text, want text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE got text;
BEGIN
  PERFORM set_config('request.jwt.claims', json_strip_nulls(json_build_object('sub', nullif(uid, ''), 'role', r))::text, true);
  EXECUTE format('SET LOCAL ROLE %I', r);
  EXECUTE format('WITH q AS (%s) SELECT coalesce(string_agg(right(id::text, 1), '','' ORDER BY id), '''') FROM q', stmt) INTO got;
  RESET ROLE;
  INSERT INTO pg_temp.results VALUES (format('%s (%s)', name, coalesce(nullif(want, ''), 'none')), got = want);
END $$;

SELECT NULL FROM (SELECT current_setting('t.o') AS o, current_setting('t.m') AS m, current_setting('t.r') AS r,
    $q$SELECT id FROM reports WHERE id::text LIKE '%225c00_'$q$ AS rs,
    $q$UPDATE reports SET status = 'reviewing' WHERE id::text LIKE '%225c00_' RETURNING id$q$ AS ru,
    $q$SELECT id FROM audit_log WHERE id::text LIKE '%225d00_'$q$ AS au) p, LATERAL (
  SELECT pg_temp.sees('community owner reads reports', 'authenticated', p.o, p.rs, '2')
  UNION ALL SELECT pg_temp.sees('community owner updates reports', 'authenticated', p.o, p.ru, '2')
  UNION ALL SELECT pg_temp.sees('community owner reads the audit log', 'authenticated', p.o, p.au, '2')
  UNION ALL SELECT pg_temp.sees('moderator reads reports of their space', 'authenticated', p.m, p.rs, '1')
  UNION ALL SELECT pg_temp.sees('moderator updates reports of their space', 'authenticated', p.m, p.ru, '1')
  UNION ALL SELECT pg_temp.sees('moderator reads the audit log of their space', 'authenticated', p.m, p.au, '1')
  UNION ALL SELECT pg_temp.sees('reporter reads their own reports', 'authenticated', p.r, p.rs, '1,2')
  UNION ALL SELECT pg_temp.sees('reporter updates no reports', 'authenticated', p.r, p.ru, '')
  UNION ALL SELECT pg_temp.sees('reporter reads no audit log', 'authenticated', p.r, p.au, '')
  UNION ALL SELECT pg_temp.sees('signed out: reports', 'anon', '', p.rs, '')
  UNION ALL SELECT pg_temp.sees('signed out: updating reports', 'anon', '', p.ru, '')
  UNION ALL SELECT pg_temp.sees('signed out: audit log', 'anon', '', p.au, '')
) c;

INSERT INTO pg_temp.results
SELECT 'is_community_owner: SECURITY DEFINER, search_path pinned, not for anon', p.prosecdef
  AND p.proconfig = ARRAY['search_path=public, pg_temp']
  AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
  AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
FROM pg_proc p WHERE p.oid = to_regprocedure('private.is_community_owner(uuid)');

SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END)
FROM pg_temp.results;
ROLLBACK;
