-- Regression suite for migration 064 (community settings, registrations and
-- space ownership belong to their owners).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 064
-- twice (it is idempotent), then acts as real `anon` / `authenticated` users
-- (forged request.jwt.claims).
--
-- Local stack:
--
--   docker cp supabase/migrations/064_community_administration.sql supabase_db_protocode-chat:/tmp/064.sql
--   docker cp supabase/tests/064_community_administration.sql      supabase_db_protocode-chat:/tmp/t064.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t064.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where 064 is already applied,
-- drop the two \i lines. Anywhere other than a local stack, run it only as a
-- rolled-back dry run.
--
-- Requires a database at 061 or later with at least three profiles.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

\i /tmp/064.sql
\i /tmp/064.sql

-- ── Fixtures (as postgres, all rolled back) ────────────────────────────────
-- O: the community owner, without any role. S: owner and administrator of a
-- space. U: a member with "Manage Space" there.
SELECT NULL FROM set_config('t.o', coalesce((SELECT owner_id::text FROM community_settings), (SELECT id::text FROM profiles ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.s', coalesce((SELECT id::text FROM profiles WHERE id::text <> current_setting('t.o') ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.u', coalesce((SELECT id::text FROM profiles WHERE id::text NOT IN (current_setting('t.o'), current_setting('t.s')) ORDER BY created_at, id LIMIT 1), ''), true);
DO $$
BEGIN
  IF current_setting('t.o') = '' OR current_setting('t.s') = '' OR current_setting('t.u') = '' THEN
    RAISE EXCEPTION 'fixtures: need three profiles';
  END IF;
END $$;
DELETE FROM user_roles WHERE user_id = current_setting('t.o')::uuid;
UPDATE community_settings SET owner_id = current_setting('t.o')::uuid, setup_complete = true;
INSERT INTO servers (id, name, owner_id) VALUES ('00000000-0000-0000-0000-00000227a001', 'fixture-064', current_setting('t.s')::uuid);
INSERT INTO members (server_id, user_id, role) VALUES
  ('00000000-0000-0000-0000-00000227a001', current_setting('t.s')::uuid, 'owner'),
  ('00000000-0000-0000-0000-00000227a001', current_setting('t.u')::uuid, 'member');
INSERT INTO roles (id, server_id, name, permissions) VALUES
  ('00000000-0000-0000-0000-00000227b001', '00000000-0000-0000-0000-00000227a001', 'Owner', 1099511627776),
  ('00000000-0000-0000-0000-00000227b002', '00000000-0000-0000-0000-00000227a001', 'Manager', 1);
INSERT INTO user_roles (user_id, role_id) VALUES
  (current_setting('t.s')::uuid, '00000000-0000-0000-0000-00000227b001'),
  (current_setting('t.u')::uuid, '00000000-0000-0000-0000-00000227b002');

CREATE TABLE pg_temp.results (name text, ok boolean);
-- step: the number of changed rows, or the SQLSTATE of the refusal. The change
-- is taken back. {o} {s} {u} are the users.
CREATE FUNCTION pg_temp.step(name text, who text, stmt text, want text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE n int; got text; k text; r text := CASE who WHEN 'anon' THEN 'anon' ELSE 'authenticated' END;
BEGIN
  FOREACH k IN ARRAY ARRAY['o', 's', 'u'] LOOP
    stmt := replace(stmt, '{' || k || '}', quote_literal(current_setting('t.' || k)));
  END LOOP;
  PERFORM set_config('request.jwt.claims', json_strip_nulls(json_build_object(
    'sub', CASE WHEN who <> 'anon' THEN current_setting('t.' || who) END, 'role', r))::text, true);
  BEGIN
    EXECUTE format('SET LOCAL ROLE %I', r);
    EXECUTE stmt;
    GET DIAGNOSTICS n = ROW_COUNT;
    got := n::text;
    RAISE EXCEPTION USING ERRCODE = 'ZZ001';
  EXCEPTION WHEN SQLSTATE 'ZZ001' THEN NULL; WHEN OTHERS THEN got := SQLSTATE;
  END;
  RESET ROLE;
  INSERT INTO pg_temp.results VALUES (format('%s: %s [%s]', who, name, want), got = want);
END $$;

SELECT NULL FROM (SELECT
    $q$UPDATE community_settings SET name = 'x', registration_mode = 'closed'$q$ AS cs,
    $q$UPDATE profiles SET account_status = CASE account_status WHEN 'active' THEN 'pending' ELSE 'active' END WHERE id = {u}$q$ AS st,
    $q$UPDATE servers SET name = 'x' WHERE id = '00000000-0000-0000-0000-00000227a001'$q$ AS sn,
    $q$UPDATE servers SET owner_id = {u} WHERE id = '00000000-0000-0000-0000-00000227a001'$q$ AS so) q, LATERAL (
  SELECT pg_temp.step('community owner edits the settings', 'o', q.cs, '1')
  UNION ALL SELECT pg_temp.step('space owner edits the settings', 's', q.cs, '0')
  UNION ALL SELECT pg_temp.step('space manager edits the settings', 'u', q.cs, '0')
  UNION ALL SELECT pg_temp.step('signed out: edits the settings', 'anon', q.cs, '0')
  UNION ALL SELECT pg_temp.step('community owner approves an account', 'o', q.st, '1')
  UNION ALL SELECT pg_temp.step('space owner approves an account', 's', q.st, '0')
  UNION ALL SELECT pg_temp.step('somebody approves themselves', 'u', q.st, '42501')
  UNION ALL SELECT pg_temp.step('somebody edits their own profile', 'u', $q$UPDATE profiles SET bio = 'x' WHERE id = {u}$q$, '1')
  UNION ALL SELECT pg_temp.step('space owner renames the space', 's', q.sn, '1')
  UNION ALL SELECT pg_temp.step('space manager renames the space', 'u', q.sn, '1')
  UNION ALL SELECT pg_temp.step('space owner hands the space over', 's', q.so, '1')
  UNION ALL SELECT pg_temp.step('space manager takes the space over', 'u', q.so, '42501')
) c;

-- The setup wizard, before setup is complete.
UPDATE community_settings SET setup_complete = false;
SELECT NULL FROM pg_temp.step('settings can be edited during setup', 's', $q$UPDATE community_settings SET name = 'x', setup_complete = true$q$, '1');
SELECT NULL FROM pg_temp.step('ownership can not be taken during setup', 's', $q$UPDATE community_settings SET owner_id = {s}$q$, '42501');

INSERT INTO pg_temp.results
SELECT 'is_registration_moderator: SECURITY DEFINER, search_path pinned, authenticated only', p.prosecdef
  AND p.proconfig = ARRAY['search_path=public, pg_temp']
  AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
  AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
FROM pg_proc p WHERE p.oid = to_regprocedure('private.is_registration_moderator(uuid)');
INSERT INTO pg_temp.results
SELECT 'guard_server_update: not callable through the API', NOT has_function_privilege('anon', p.oid, 'EXECUTE')
  AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
FROM pg_proc p WHERE p.oid = to_regprocedure('public.guard_server_update()');

SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END)
FROM pg_temp.results;
ROLLBACK;
