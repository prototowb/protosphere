-- Regression suite for migration 059 (integration RPCs for signed-in callers
-- only).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 059
-- twice (it is idempotent), checks the grants and that nothing else about the
-- two functions changed, then calls them as real `anon` / `authenticated` /
-- `service_role` users (forged request.jwt.claims).
--
-- Local stack:
--
--   docker cp supabase/migrations/059_integration_rpc_grants.sql supabase_db_protocode-chat:/tmp/059.sql
--   docker cp supabase/tests/059_integration_rpc_grants.sql      supabase_db_protocode-chat:/tmp/t059.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t059.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where 059 is already applied,
-- drop the two \i lines. Anywhere other than a local stack, run it only as a
-- rolled-back dry run.
--
-- Requires a database at 057 or later with at least two profiles.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

-- ── Before 059: what must not change ───────────────────────────────────────
CREATE TEMP TABLE rpc0 AS
  SELECT p.oid, md5(p.prosrc) AS src, p.proconfig, p.prosecdef, p.provolatile, p.proowner,
         pg_get_function_result(p.oid) AS result
  FROM pg_proc p
  WHERE p.oid IN ('public.get_connectable_integrations(uuid)'::regprocedure, 'public.get_public_user_integrations(uuid)'::regprocedure);

\i /tmp/059.sql
\i /tmp/059.sql

-- ── Fixtures (as postgres, all rolled back) ────────────────────────────────
-- V: a profile with a connected integration (one public, one hidden, one
-- private field). U: another profile.
SELECT NULL FROM set_config('t.v', (SELECT id::text FROM profiles ORDER BY created_at, id LIMIT 1), true);
SELECT NULL FROM set_config('t.u', (SELECT id::text FROM profiles WHERE id <> current_setting('t.v')::uuid
  ORDER BY created_at, id LIMIT 1), true);
DO $$
BEGIN
  IF coalesce(current_setting('t.v', true), '') = '' OR coalesce(current_setting('t.u', true), '') = '' THEN
    RAISE EXCEPTION 'fixtures: need two profiles';
  END IF;
END $$;
INSERT INTO integrations (id, name, slug, api_base_url, auth_mode, created_by)
  VALUES ('00000000-0000-0000-0000-0000000219a1', 'T', 't-fixture-059', 'https://x.test', 'same_domain_cookie', current_setting('t.v')::uuid);
INSERT INTO integration_field_schemas (integration_id, field_key, label, field_type, default_visibility) VALUES
  ('00000000-0000-0000-0000-0000000219a1', 'pub', 'P', 'number', 'public'),
  ('00000000-0000-0000-0000-0000000219a1', 'secret', 'S', 'number', 'hidden'),
  ('00000000-0000-0000-0000-0000000219a1', 'mine', 'M', 'number', 'private');
INSERT INTO user_integrations (user_id, integration_id, synced_data, connection_token) VALUES
  (current_setting('t.v')::uuid, '00000000-0000-0000-0000-0000000219a1',
   '{"pub":{"value":1},"secret":{"value":2},"mine":{"value":3}}', 'tok');

CREATE FUNCTION pg_temp.act(uid text) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  SELECT set_config('request.jwt.claim.sub', uid, true);
$$;
CREATE TABLE pg_temp.results (name text, ok boolean);
GRANT ALL ON pg_temp.results TO authenticated, anon, service_role;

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
-- expect_error: statement must raise the given SQLSTATE.
CREATE FUNCTION pg_temp.expect_error(name text, stmt text, state text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  EXECUTE stmt;
  INSERT INTO pg_temp.results VALUES (name, false);
EXCEPTION WHEN OTHERS THEN
  IF SQLSTATE <> state THEN RAISE NOTICE '% raised % (%), expected %', name, SQLSTATE, SQLERRM, state; END IF;
  INSERT INTO pg_temp.results VALUES (name, SQLSTATE = state);
END $$;
GRANT EXECUTE ON FUNCTION pg_temp.check(text, text), pg_temp.expect_error(text, text, text), pg_temp.act(text)
  TO authenticated, anon, service_role;

-- ── Catalog ─────────────────────────────────────────────────────────────────
INSERT INTO pg_temp.results
SELECT format('%s: EXECUTE anon=f authenticated=t service_role=t, no PUBLIC entry', p.oid::regprocedure),
       NOT has_function_privilege('anon', p.oid, 'EXECUTE')
   AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
   AND has_function_privilege('service_role', p.oid, 'EXECUTE')
   AND NOT EXISTS (SELECT 1 FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
                   WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE')
FROM pg_proc p JOIN pg_temp.rpc0 r ON r.oid = p.oid;
INSERT INTO pg_temp.results
SELECT format('%s: body, result type, settings, SECURITY DEFINER, volatility and owner unchanged', p.oid::regprocedure),
       md5(p.prosrc) = r.src AND p.proconfig IS NOT DISTINCT FROM r.proconfig AND p.prosecdef = r.prosecdef
   AND p.provolatile = r.provolatile AND p.proowner = r.proowner AND pg_get_function_result(p.oid) = r.result
FROM pg_proc p JOIN pg_temp.rpc0 r ON r.oid = p.oid;
SELECT pg_temp.check('both functions found', $q$(SELECT count(*) = 2 FROM pg_temp.rpc0)$q$);
-- 057's sweep, now without exceptions. Before 058 the RLS helpers are still in
-- public; they are the only other SECURITY DEFINER functions anon may run.
SELECT pg_temp.check('anon executes no SECURITY DEFINER function in public (bar the RLS helpers before 058)', $q$NOT EXISTS (
  SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef
    AND has_function_privilege('anon', p.oid, 'EXECUTE')
    AND p.proname NOT IN ('is_server_member', 'has_role_or_above', 'is_dm_member', 'user_has_permission'))$q$);

-- ── anon ────────────────────────────────────────────────────────────────────
SET ROLE anon;
SELECT NULL FROM set_config('request.jwt.claims', '{"role":"anon"}', true);
SELECT NULL FROM set_config('request.jwt.claim.sub', '', true);
SELECT pg_temp.expect_error('anon: get_connectable_integrations() denied (42501)',
  $q$SELECT count(*) FROM public.get_connectable_integrations()$q$, '42501');
SELECT pg_temp.expect_error('anon: get_connectable_integrations(id) denied (42501)',
  $q$SELECT count(*) FROM public.get_connectable_integrations('00000000-0000-0000-0000-0000000219a1')$q$, '42501');
SELECT pg_temp.expect_error('anon: get_public_user_integrations denied (42501)',
  format($q$SELECT count(*) FROM public.get_public_user_integrations(%L)$q$, current_setting('t.v')), '42501');

-- ── authenticated ───────────────────────────────────────────────────────────
RESET ROLE;
SET ROLE authenticated;
SELECT pg_temp.act(current_setting('t.u'));
SELECT pg_temp.check('U lists connectable integrations (no argument, as Settings does)',
  $q$(SELECT count(*) = 1 FROM public.get_connectable_integrations() WHERE slug = 't-fixture-059')$q$);
SELECT pg_temp.check('U reads one integration by id (as syncData does)',
  $q$(SELECT count(*) = 1 FROM public.get_connectable_integrations('00000000-0000-0000-0000-0000000219a1'))$q$);
SELECT pg_temp.check('U reads V''s public fields only (profile and member directory)', format(
  $q$(SELECT count(*) = 1 FROM public.get_public_user_integrations(%L)
      WHERE synced_data ? 'pub' AND NOT synced_data ? 'secret' AND NOT synced_data ? 'mine')$q$, current_setting('t.v')));
SELECT pg_temp.act(current_setting('t.v'));
SELECT pg_temp.check('V reads own private field, not the hidden one', format(
  $q$(SELECT count(*) = 1 FROM public.get_public_user_integrations(%L)
      WHERE synced_data ? 'mine' AND NOT synced_data ? 'secret')$q$, current_setting('t.v')));

-- ── service_role ────────────────────────────────────────────────────────────
RESET ROLE;
SET ROLE service_role;
SELECT pg_temp.check('service_role calls both', format(
  $q$(SELECT count(*) >= 1 FROM public.get_connectable_integrations())
     AND (SELECT count(*) = 1 FROM public.get_public_user_integrations(%L)
          WHERE integration_id = '00000000-0000-0000-0000-0000000219a1')$q$, current_setting('t.v')));

RESET ROLE;
SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END)
FROM pg_temp.results;
ROLLBACK;
