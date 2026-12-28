-- Regression suite for migration 061 (new functions start without API access).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 061
-- twice (it is idempotent), checks that no existing grant changed, then creates
-- probe functions and calls them as real `anon` / `authenticated` /
-- `service_role` users.
--
-- Local stack:
--
--   docker cp supabase/migrations/061_default_function_privileges.sql supabase_db_protocode-chat:/tmp/061.sql
--   docker cp supabase/tests/061_default_function_privileges.sql      supabase_db_protocode-chat:/tmp/t061.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t061.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where 061 is already applied,
-- drop the two \i lines. Anywhere other than a local stack, run it only as a
-- rolled-back dry run.
--
-- Requires a database at 058 or later. Needs no rows.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

-- ── Before 061: what must not change ───────────────────────────────────────
CREATE TEMP TABLE fn0 AS SELECT p.oid, p.proacl::text AS acl FROM pg_proc p;
CREATE TEMP TABLE def0 AS
  SELECT defaclrole, defaclnamespace, defaclobjtype, defaclacl::text AS acl FROM pg_default_acl
  WHERE defaclobjtype <> 'f' OR defaclrole <> 'postgres'::regrole;

\i /tmp/061.sql
\i /tmp/061.sql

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
-- may: which of anon / authenticated / service_role / PUBLIC may execute it,
-- e.g. '--s-'.
CREATE FUNCTION pg_temp.may(fn regprocedure) RETURNS text LANGUAGE sql AS $$
  SELECT (CASE WHEN has_function_privilege('anon', fn, 'EXECUTE') THEN 'a' ELSE '-' END)
      || (CASE WHEN has_function_privilege('authenticated', fn, 'EXECUTE') THEN 'u' ELSE '-' END)
      || (CASE WHEN has_function_privilege('service_role', fn, 'EXECUTE') THEN 's' ELSE '-' END)
      || (CASE WHEN EXISTS (SELECT 1 FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x
                            WHERE p.oid = fn AND x.grantee = 0 AND x.privilege_type = 'EXECUTE') THEN 'P' ELSE '-' END)
$$;
-- pg_temp functions get the new defaults too, so they need grants.
GRANT EXECUTE ON FUNCTION pg_temp.check(text, text), pg_temp.expect_error(text, text, text), pg_temp.may(regprocedure)
  TO authenticated, anon, service_role;

-- ── Nothing that exists changed ─────────────────────────────────────────────
SELECT NULL FROM pg_temp.check('every existing function keeps its grants', $q$NOT EXISTS (
  SELECT 1 FROM pg_temp.fn0 f LEFT JOIN pg_proc p ON p.oid = f.oid WHERE p.oid IS NULL OR p.proacl::text IS DISTINCT FROM f.acl)$q$);
SELECT NULL FROM pg_temp.check('table and sequence defaults, and other roles'' defaults, are unchanged', $q$NOT EXISTS (
  (SELECT defaclrole, defaclnamespace, defaclobjtype, defaclacl::text FROM pg_default_acl WHERE defaclobjtype <> 'f' OR defaclrole <> 'postgres'::regrole
   EXCEPT SELECT * FROM pg_temp.def0)
  UNION ALL
  (SELECT * FROM pg_temp.def0
   EXCEPT SELECT defaclrole, defaclnamespace, defaclobjtype, defaclacl::text FROM pg_default_acl))$q$);

-- ── New functions ───────────────────────────────────────────────────────────
CREATE FUNCTION public.t061_definer() RETURNS int LANGUAGE sql SECURITY DEFINER SET search_path = '' AS 'SELECT 1';
CREATE FUNCTION public.t061_invoker() RETURNS int LANGUAGE sql SET search_path = '' AS 'SELECT 1';
CREATE PROCEDURE public.t061_proc() LANGUAGE sql AS 'SELECT 1';
CREATE FUNCTION private.t061_helper() RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path = '' AS 'SELECT true';
CREATE FUNCTION extensions.t061_ext() RETURNS int LANGUAGE sql SET search_path = '' AS 'SELECT 1';

SELECT NULL FROM pg_temp.check('public, SECURITY DEFINER: service_role only', $q$pg_temp.may('public.t061_definer()') = '--s-'$q$);
SELECT NULL FROM pg_temp.check('public, SECURITY INVOKER: service_role only', $q$pg_temp.may('public.t061_invoker()') = '--s-'$q$);
SELECT NULL FROM pg_temp.check('public, procedure: service_role only', $q$pg_temp.may('public.t061_proc()') = '--s-'$q$);
SELECT NULL FROM pg_temp.check('private: no API role', $q$pg_temp.may('private.t061_helper()') = '----'$q$);
SELECT NULL FROM pg_temp.check('extensions: everyone, as before', $q$pg_temp.may('extensions.t061_ext()') = 'ausP'$q$);

-- ── Granting, replacing, recreating ─────────────────────────────────────────
GRANT EXECUTE ON FUNCTION public.t061_invoker() TO authenticated;
SELECT NULL FROM pg_temp.check('a GRANT to authenticated opens it for that role only', $q$pg_temp.may('public.t061_invoker()') = '-us-'$q$);
CREATE OR REPLACE FUNCTION public.t061_invoker() RETURNS int LANGUAGE sql SET search_path = '' AS 'SELECT 2';
SELECT NULL FROM pg_temp.check('CREATE OR REPLACE keeps the grants', $q$pg_temp.may('public.t061_invoker()') = '-us-' AND public.t061_invoker() = 2$q$);
CREATE FUNCTION public.t061_dropped() RETURNS int LANGUAGE sql AS 'SELECT 1';
GRANT EXECUTE ON FUNCTION public.t061_dropped() TO authenticated;
DROP FUNCTION public.t061_dropped();
CREATE FUNCTION public.t061_dropped() RETURNS int LANGUAGE sql AS 'SELECT 1';
SELECT NULL FROM pg_temp.check('DROP + CREATE starts from the defaults again', $q$pg_temp.may('public.t061_dropped()') = '--s-'$q$);

-- ── Calls, a policy and a trigger ───────────────────────────────────────────
-- t061_rows: its policy calls the private helper; its trigger function has no
-- API grant.
CREATE TABLE public.t061_rows (id int PRIMARY KEY, stamped boolean);
INSERT INTO public.t061_rows VALUES (1, false);
ALTER TABLE public.t061_rows ENABLE ROW LEVEL SECURITY;
CREATE POLICY t061_all ON public.t061_rows FOR ALL TO authenticated
  USING (private.t061_helper()) WITH CHECK (private.t061_helper());
CREATE FUNCTION public.t061_stamp() RETURNS trigger LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN NEW.stamped := true; RETURN NEW; END $$;
CREATE TRIGGER t061_stamp BEFORE INSERT ON public.t061_rows FOR EACH ROW EXECUTE FUNCTION public.t061_stamp();

SET ROLE anon;
SELECT NULL FROM pg_temp.expect_error('anon: calling a new function is denied (42501)', 'SELECT public.t061_definer()', '42501');
RESET ROLE;
SET ROLE authenticated;
SELECT NULL FROM pg_temp.expect_error('authenticated: calling a new function is denied (42501)', 'SELECT public.t061_definer()', '42501');
SELECT NULL FROM pg_temp.check('authenticated: calling a granted function works', 'public.t061_invoker() = 2');
SELECT NULL FROM pg_temp.expect_error('a policy whose private helper has no grant fails (42501)', 'SELECT count(*) FROM public.t061_rows', '42501');
RESET ROLE;
GRANT EXECUTE ON FUNCTION private.t061_helper() TO authenticated;
SET ROLE authenticated;
SELECT NULL FROM pg_temp.check('the same policy works once the helper is granted', '(SELECT count(*) = 1 FROM public.t061_rows)');
INSERT INTO public.t061_rows (id) VALUES (2);
SELECT NULL FROM pg_temp.check('a trigger function needs no grant to fire',
  $q$(SELECT stamped FROM public.t061_rows WHERE id = 2) AND pg_temp.may('public.t061_stamp()') = '--s-'$q$);
RESET ROLE;
SET ROLE service_role;
SELECT NULL FROM pg_temp.check('service_role: calling a new function works', 'public.t061_definer() = 1');
RESET ROLE;

SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END)
FROM pg_temp.results;
ROLLBACK;
