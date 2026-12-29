-- Regression suite for migration 062 (insert rule of members).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 062
-- twice (it is idempotent) and then adds membership rows as real `anon` /
-- `authenticated` users (forged request.jwt.claims).
--
-- Local stack:
--
--   docker cp supabase/migrations/062_member_insert_rule.sql supabase_db_protocode-chat:/tmp/062.sql
--   docker cp supabase/tests/062_member_insert_rule.sql      supabase_db_protocode-chat:/tmp/t062.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t062.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where 062 is already applied,
-- drop the two \i lines. Anywhere other than a local stack, run it only as a
-- rolled-back dry run.
--
-- Requires a database at 061 or later with at least two profiles.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

\i /tmp/062.sql
\i /tmp/062.sql

-- ── Fixtures (as postgres, all rolled back) ────────────────────────────────
-- O owns five new spaces, U is another profile and joins none of them yet:
-- 1 public, 2 restricted, 3 private, 4 public with U banned, 5 public.
SELECT NULL FROM set_config('t.o', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.u', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id OFFSET 1 LIMIT 1), ''), true);
DO $$
BEGIN
  IF current_setting('t.o') = '' OR current_setting('t.u') = '' THEN
    RAISE EXCEPTION 'fixtures: need two profiles';
  END IF;
END $$;
INSERT INTO servers (id, name, owner_id, visibility)
SELECT ('00000000-0000-0000-0000-00000224a00' || v.n)::uuid, 'fixture-062', current_setting('t.o')::uuid, v.vis
FROM (VALUES (1, 'public'), (2, 'restricted'), (3, 'private'), (4, 'public'), (5, 'public')) AS v(n, vis);
INSERT INTO bans (server_id, user_id, banned_by)
  VALUES ('00000000-0000-0000-0000-00000224a004', current_setting('t.u')::uuid, current_setting('t.o')::uuid);

CREATE TABLE pg_temp.results (name text, ok boolean);
CREATE FUNCTION pg_temp.act(uid text, r text) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims', json_strip_nulls(json_build_object('sub', nullif(uid, ''), 'role', r))::text, true);
$$;
GRANT EXECUTE ON FUNCTION pg_temp.act(text, text) TO authenticated;
-- joins: as role r and user `uid`, insert a row for `who`; compare whether it
-- was accepted. Each accepted row is taken back.
CREATE FUNCTION pg_temp.joins(name text, r text, uid text, who text, space int, member_role text, want boolean)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE got boolean; sid uuid := ('00000000-0000-0000-0000-00000224a00' || space)::uuid;
BEGIN
  PERFORM pg_temp.act(uid, r);
  BEGIN
    EXECUTE format('SET LOCAL ROLE %I', r);
    INSERT INTO members (server_id, user_id, role) VALUES (sid, who::uuid, member_role);
    got := true;
    RAISE EXCEPTION USING ERRCODE = 'ZZ001';
  EXCEPTION
    WHEN SQLSTATE 'ZZ001' THEN NULL;
    WHEN insufficient_privilege OR foreign_key_violation THEN got := false;
  END;
  RESET ROLE;
  INSERT INTO pg_temp.results VALUES (name, got IS NOT DISTINCT FROM want);
END $$;

SELECT NULL FROM (SELECT current_setting('t.o') AS o, current_setting('t.u') AS u) p, LATERAL (
  SELECT pg_temp.joins('public space, as member: accepted',               'authenticated', p.u, p.u, 1, 'member', true)
  UNION ALL SELECT pg_temp.joins('restricted space, as member: accepted',     'authenticated', p.u, p.u, 2, 'member', true)
  UNION ALL SELECT pg_temp.joins('private space, as member: refused',         'authenticated', p.u, p.u, 3, 'member', false)
  UNION ALL SELECT pg_temp.joins('banned, as member: refused',                'authenticated', p.u, p.u, 4, 'member', false)
  UNION ALL SELECT pg_temp.joins('banned, as owner: refused',                 'authenticated', p.u, p.u, 4, 'owner', false)
  UNION ALL SELECT pg_temp.joins('public space, as moderator: refused',       'authenticated', p.u, p.u, 1, 'moderator', false)
  UNION ALL SELECT pg_temp.joins('public space, as admin: refused',           'authenticated', p.u, p.u, 1, 'admin', false)
  UNION ALL SELECT pg_temp.joins('public space, as owner: refused',           'authenticated', p.u, p.u, 1, 'owner', false)
  UNION ALL SELECT pg_temp.joins('private space, as owner: refused',          'authenticated', p.u, p.u, 3, 'owner', false)
  UNION ALL SELECT pg_temp.joins('own public space, as owner: accepted',      'authenticated', p.o, p.o, 1, 'owner', true)
  UNION ALL SELECT pg_temp.joins('own private space, as owner: accepted',     'authenticated', p.o, p.o, 3, 'owner', true)
  UNION ALL SELECT pg_temp.joins('own private space, as member: accepted',    'authenticated', p.o, p.o, 3, 'member', true)
  UNION ALL SELECT pg_temp.joins('own space, as moderator: refused',          'authenticated', p.o, p.o, 1, 'moderator', false)
  UNION ALL SELECT pg_temp.joins('a row for somebody else: refused',          'authenticated', p.o, p.u, 1, 'member', false)
  UNION ALL SELECT pg_temp.joins('a space that does not exist: refused',      'authenticated', p.u, p.u, 9, 'member', false)
  UNION ALL SELECT pg_temp.joins('signed out: refused',                       'anon',          '',  p.u, 1, 'member', false)
) c;

-- ── The flows around it ─────────────────────────────────────────────────────
-- O joins space 5 as its owner and U as a member; O makes U a moderator, U
-- leaves again.
CREATE FUNCTION pg_temp.flow() RETURNS void LANGUAGE plpgsql AS $$
DECLARE s uuid := '00000000-0000-0000-0000-00000224a005'; n int; r text;
BEGIN
  PERFORM pg_temp.act(current_setting('t.o'), 'authenticated');
  SET LOCAL ROLE authenticated;
  INSERT INTO members (server_id, user_id, role) VALUES (s, current_setting('t.o')::uuid, 'owner');
  PERFORM pg_temp.act(current_setting('t.u'), 'authenticated');
  INSERT INTO members (server_id, user_id, role) VALUES (s, current_setting('t.u')::uuid, 'member');
  UPDATE members SET role = 'owner' WHERE server_id = s AND user_id = current_setting('t.u')::uuid;
  GET DIAGNOSTICS n = ROW_COUNT;
  RESET ROLE;
  INSERT INTO pg_temp.results VALUES ('a member cannot change their own role', n = 0);
  PERFORM pg_temp.act(current_setting('t.o'), 'authenticated');
  SET LOCAL ROLE authenticated;
  UPDATE members SET role = 'moderator' WHERE server_id = s AND user_id = current_setting('t.u')::uuid RETURNING role INTO r;
  RESET ROLE;
  INSERT INTO pg_temp.results VALUES ('the owner makes a member a moderator', r = 'moderator');
  PERFORM pg_temp.act(current_setting('t.u'), 'authenticated');
  SET LOCAL ROLE authenticated;
  DELETE FROM members WHERE server_id = s AND user_id = current_setting('t.u')::uuid;
  GET DIAGNOSTICS n = ROW_COUNT;
  RESET ROLE;
  INSERT INTO pg_temp.results VALUES ('a member leaves', n = 1);
END $$;
SELECT NULL FROM pg_temp.flow();

-- ── The helper ──────────────────────────────────────────────────────────────
INSERT INTO pg_temp.results
SELECT 'can_join_space: SECURITY DEFINER, search_path pinned, not for anon', p.prosecdef
  AND p.proconfig = ARRAY['search_path=public, pg_temp']
  AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
  AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
FROM pg_proc p WHERE p.oid = to_regprocedure('private.can_join_space(uuid,uuid,text)');

SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END)
FROM pg_temp.results;
ROLLBACK;
