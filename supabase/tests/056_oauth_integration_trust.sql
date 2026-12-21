-- Regression suite for migration 056 (sign in to apps with Protosphere).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 056
-- (idempotent, so it also runs on a database already at 056), builds
-- fixtures, then acts as real `authenticated` / `anon` users (forged
-- request.jwt.claims) and checks the trust lookup and who may write the new
-- columns.
--
-- LOCAL STACK ONLY. Never run against a linked/hosted project.
--
--   docker cp supabase/migrations/056_oauth_integration_trust.sql supabase_db_protocode-chat:/tmp/056.sql
--   docker cp supabase/tests/056_oauth_integration_trust.sql      supabase_db_protocode-chat:/tmp/t056.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t056.sql
--
-- Every line of output should start with PASS. Requires the local DB at 055
-- or later, a community owner and one ordinary member. From 058 the RLS
-- helpers live in schema private: there, change the fixture's
-- public.is_registration_moderator to private.is_registration_moderator.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;
\i /tmp/056.sql

-- Fixtures (as postgres): O = community owner, U = ordinary member.
SELECT NULL FROM set_config('t.o', (SELECT owner_id::text FROM community_settings LIMIT 1), true);
SELECT NULL FROM set_config('t.u', (SELECT id::text FROM profiles p
  WHERE p.id <> current_setting('t.o')::uuid AND NOT public.is_registration_moderator(p.id) ORDER BY id LIMIT 1), true);
-- T: trusted + enabled. N: linked but not trusted. D: trusted but disabled.
INSERT INTO integrations (id, name, slug, api_base_url, auth_mode, created_by, oauth_client_id, oauth_trusted, enabled) VALUES
  ('00000000-0000-0000-0000-0000000056a1', 'Trusted App',  't-056-trusted',  'https://t.test', 'token_exchange', current_setting('t.o')::uuid, 'client-trusted',  true,  true),
  ('00000000-0000-0000-0000-0000000056a2', 'Plain App',    't-056-plain',    'https://p.test', 'token_exchange', current_setting('t.o')::uuid, 'client-plain',    false, true),
  ('00000000-0000-0000-0000-0000000056a3', 'Disabled App', 't-056-disabled', 'https://d.test', 'token_exchange', current_setting('t.o')::uuid, 'client-disabled', true,  false);
INSERT INTO integrations (name, slug, api_base_url, auth_mode, created_by)
  VALUES ('Default App', 't-056-default', 'https://x.test', 'token_exchange', current_setting('t.o')::uuid);

CREATE FUNCTION pg_temp.act(uid text) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  SELECT set_config('request.jwt.claim.sub', uid, true);
$$;
CREATE TABLE pg_temp.results (name text, ok boolean);
GRANT ALL ON pg_temp.results TO authenticated, anon;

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
-- expect_blocked: statement must raise 42501 or affect 0 rows.
CREATE FUNCTION pg_temp.expect_blocked(name text, stmt text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE n int;
BEGIN
  EXECUTE stmt; GET DIAGNOSTICS n = ROW_COUNT;
  INSERT INTO pg_temp.results VALUES (name, n = 0);
EXCEPTION WHEN insufficient_privilege THEN
  INSERT INTO pg_temp.results VALUES (name, true);
END $$;
-- expect_ok: statement must succeed and affect >= 1 row.
CREATE FUNCTION pg_temp.expect_ok(name text, stmt text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE n int;
BEGIN
  EXECUTE stmt; GET DIAGNOSTICS n = ROW_COUNT;
  INSERT INTO pg_temp.results VALUES (name, n >= 1);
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
  INSERT INTO pg_temp.results VALUES (name, SQLSTATE = state);
END $$;
GRANT EXECUTE ON FUNCTION pg_temp.check(text, text), pg_temp.expect_blocked(text, text), pg_temp.expect_ok(text, text), pg_temp.act(text) TO authenticated, anon;

-- ── Function definition ─────────────────────────────────────────────────────
SELECT pg_temp.check('security definer', $q$(SELECT prosecdef FROM pg_proc WHERE oid = 'public.get_oauth_client_trust(text)'::regprocedure)$q$);
SELECT pg_temp.check('search_path pinned', $q$(SELECT 'search_path=public' = ANY(proconfig) FROM pg_proc WHERE oid = 'public.get_oauth_client_trust(text)'::regprocedure)$q$);
SELECT pg_temp.check('authenticated may execute', $q$has_function_privilege('authenticated', 'public.get_oauth_client_trust(text)', 'EXECUTE')$q$);
SELECT pg_temp.check('anon may not execute', $q$NOT has_function_privilege('anon', 'public.get_oauth_client_trust(text)', 'EXECUTE')$q$);
SELECT pg_temp.check('public has no grant', $q$NOT EXISTS (
  SELECT 1 FROM pg_proc p, aclexplode(p.proacl) a
  WHERE p.oid = 'public.get_oauth_client_trust(text)'::regprocedure AND a.grantee = 0)$q$);
SELECT pg_temp.check('new integration: no client, not trusted', $q$(SELECT oauth_client_id IS NULL AND NOT oauth_trusted FROM integrations WHERE slug = 't-056-default')$q$);
SELECT pg_temp.expect_error('blank client id rejected', $q$UPDATE integrations SET oauth_client_id = '  ' WHERE slug = 't-056-plain'$q$, '23514');
SELECT pg_temp.expect_error('duplicate client id rejected', $q$UPDATE integrations SET oauth_client_id = 'client-trusted' WHERE slug = 't-056-plain'$q$, '23505');

-- ── Ordinary member U: lookup works, writes are blocked ────────────────────
SET ROLE authenticated;
SELECT pg_temp.act(current_setting('t.u'));
SELECT pg_temp.check('trusted + enabled -> trusted', $q$(SELECT trusted AND name = 'Trusted App' FROM public.get_oauth_client_trust('client-trusted'))$q$);
SELECT pg_temp.check('linked, not trusted -> prompt', $q$(SELECT NOT trusted AND name = 'Plain App' FROM public.get_oauth_client_trust('client-plain'))$q$);
SELECT pg_temp.check('trusted but disabled -> not trusted, no name', $q$(SELECT NOT trusted AND name IS NULL FROM public.get_oauth_client_trust('client-disabled'))$q$);
SELECT pg_temp.check('unknown client -> not trusted', $q$(SELECT NOT trusted AND name IS NULL FROM public.get_oauth_client_trust('no-such-client'))$q$);
SELECT pg_temp.check('null client -> not trusted', $q$(SELECT NOT trusted AND name IS NULL FROM public.get_oauth_client_trust(NULL))$q$);
SELECT pg_temp.check('exactly one row', $q$(SELECT count(*) = 1 FROM public.get_oauth_client_trust('no-such-client'))$q$);
SELECT pg_temp.expect_blocked('member cannot trust a client', $q$UPDATE integrations SET oauth_trusted = true WHERE slug = 't-056-plain'$q$);
SELECT pg_temp.expect_blocked('member cannot relink a client', $q$UPDATE integrations SET oauth_client_id = 'other-client' WHERE slug = 't-056-trusted'$q$);
SELECT pg_temp.expect_blocked('member cannot add an integration', format(
  $q$INSERT INTO integrations (name, slug, api_base_url, auth_mode, created_by, oauth_client_id, oauth_trusted)
     VALUES ('X', 't-056-x', 'https://x.test', 'token_exchange', %L, 'client-x', true)$q$, current_setting('t.u')));
SELECT pg_temp.expect_blocked('member cannot read the table', $q$SELECT 1 FROM integrations$q$);

-- ── anon: no lookup ─────────────────────────────────────────────────────────
RESET ROLE;
SET ROLE anon;
SELECT NULL FROM set_config('request.jwt.claims', '{"role":"anon"}', true);
SELECT pg_temp.expect_blocked('anon cannot call the lookup', $q$SELECT 1 FROM public.get_oauth_client_trust('client-trusted')$q$);

-- ── Community owner O: manages the new columns ─────────────────────────────
RESET ROLE;
SET ROLE authenticated;
SELECT pg_temp.act(current_setting('t.o'));
SELECT pg_temp.expect_ok('owner trusts a client', $q$UPDATE integrations SET oauth_trusted = true WHERE slug = 't-056-plain'$q$);
SELECT pg_temp.expect_ok('owner sets a client id', $q$UPDATE integrations SET oauth_client_id = 'client-plain-2' WHERE slug = 't-056-plain'$q$);
SELECT pg_temp.check('trust follows the owner''s change', $q$(SELECT trusted FROM public.get_oauth_client_trust('client-plain-2'))$q$);
SELECT pg_temp.expect_ok('owner clears a client id', $q$UPDATE integrations SET oauth_client_id = NULL WHERE slug = 't-056-plain'$q$);

RESET ROLE;
SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name FROM pg_temp.results;
ROLLBACK;
