-- Regression suite for migration 075 (new accounts join the home space).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 075,
-- then creates accounts like Supabase Auth does.
--
-- Local stack:
--
--   docker cp supabase/migrations/075_join_home_space.sql supabase_db_protocode-chat:/tmp/075.sql
--   docker cp supabase/tests/075_join_home_space.sql      supabase_db_protocode-chat:/tmp/t075.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t075.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where it is already applied,
-- drop the \i line. Anywhere other than a local stack, run it only as a
-- rolled-back dry run.
--
-- Requires a database at 074 with at least two profiles.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

\i /tmp/075.sql

CREATE TABLE pg_temp.results (name text, ok boolean, got text);

-- ── Fixtures (as postgres, all rolled back) ────────────────────────────────
-- O owns the spaces H, the home space, and W. H has a role for new members.
SELECT NULL FROM set_config('t.o', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.p', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id OFFSET 1 LIMIT 1), ''), true);
DO $$
BEGIN
  IF current_setting('t.o') = '' OR current_setting('t.p') = '' THEN RAISE EXCEPTION 'fixtures: need two profiles'; END IF;
END $$;
SELECT NULL FROM (VALUES ('h', 'a001'), ('w', 'a002'), ('r', 'b001')) AS v(k, n),
  LATERAL set_config('t.' || v.k, '00000000-0000-0000-0000-00000238' || v.n, true);
INSERT INTO servers (id, name, description, owner_id, visibility) VALUES
  (current_setting('t.h')::uuid, 'fixture-075 home', 'd', current_setting('t.o')::uuid, 'public'),
  (current_setting('t.w')::uuid, 'fixture-075 other', 'd', current_setting('t.o')::uuid, 'public');
INSERT INTO members (server_id, user_id, role) VALUES (current_setting('t.h')::uuid, current_setting('t.o')::uuid, 'owner');
INSERT INTO roles (id, server_id, name, permissions, is_default) VALUES (current_setting('t.r')::uuid, current_setting('t.h')::uuid, 'role r', 0, true);
INSERT INTO community_settings (name, owner_id) SELECT 'c', current_setting('t.o')::uuid WHERE NOT EXISTS (SELECT 1 FROM community_settings);
UPDATE community_settings SET home_space_id = current_setting('t.h')::uuid, registration_mode = 'open', setup_complete = true, owner_id = current_setting('t.o')::uuid;

-- account: makes the n-th account and says where it is a member and with which roles.
CREATE FUNCTION pg_temp.account(name text, n int, want text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE got text; v_id uuid := ('00000000-0000-0000-0000-00000238c' || lpad(n::text, 3, '0'))::uuid;
BEGIN
  BEGIN
    INSERT INTO auth.users (id, instance_id, aud, role, email, raw_user_meta_data, raw_app_meta_data, created_at, updated_at)
    VALUES (v_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 't075-' || n || '@example.test',
            jsonb_build_object('user_name', 't075-' || n), '{}', now(), now());
    SELECT coalesce(string_agg(s.name || ' ' || m.role || coalesce(' ' || (SELECT string_agg(r.name, ',') FROM user_roles ur JOIN roles r ON r.id = ur.role_id
      WHERE ur.user_id = v_id AND r.server_id = m.server_id), ''), '; '), 'nowhere')
    INTO got FROM members m JOIN servers s ON s.id = m.server_id WHERE m.user_id = v_id;
    IF NOT EXISTS (SELECT 1 FROM profiles WHERE id = v_id) THEN got := 'no profile'; END IF;
  EXCEPTION WHEN OTHERS THEN got := SQLSTATE || ' ' || SQLERRM;
  END;
  INSERT INTO pg_temp.results VALUES (format('%s [%s]', name, want), got = want, got);
END $$;
CREATE FUNCTION pg_temp.holds(name text, ok boolean) RETURNS void LANGUAGE sql AS $$ INSERT INTO pg_temp.results VALUES (name, coalesce(ok, false), ok::text); $$;
SELECT NULL FROM set_config('t.count', (SELECT count(*)::text FROM members), true);
\o /dev/null

SELECT pg_temp.account('a new account joins the home space with its role for new members', 1, 'fixture-075 home member role r');
SELECT pg_temp.holds('nobody else joins anything', (SELECT count(*) = current_setting('t.count')::int + 1 FROM members));

-- Leaving is final; changing the profile doesn't bring anybody back.
DELETE FROM members WHERE user_id = '00000000-0000-0000-0000-00000238c001';
UPDATE profiles SET display_name = 'other' WHERE id = '00000000-0000-0000-0000-00000238c001';
SELECT pg_temp.holds('whoever leaves stays out', NOT EXISTS (SELECT 1 FROM members WHERE user_id = '00000000-0000-0000-0000-00000238c001'));

UPDATE servers SET visibility = 'restricted' WHERE id = current_setting('t.h')::uuid;
SELECT pg_temp.account('the home space needs a code', 2, 'nowhere');
UPDATE servers SET visibility = 'private' WHERE id = current_setting('t.h')::uuid;
SELECT pg_temp.account('the home space is private', 3, 'nowhere');
UPDATE servers SET visibility = 'public' WHERE id = current_setting('t.h')::uuid;
UPDATE community_settings SET registration_mode = 'approval';
SELECT pg_temp.account('accounts need an approval', 4, 'nowhere');
UPDATE community_settings SET registration_mode = 'invite_only';
SELECT pg_temp.account('accounts need an invite', 5, 'nowhere');
UPDATE community_settings SET registration_mode = 'closed';
SELECT pg_temp.account('registration is closed', 6, 'nowhere');
UPDATE community_settings SET registration_mode = 'open', home_space_id = NULL;
SELECT pg_temp.account('there is no home space', 7, 'nowhere');
UPDATE community_settings SET home_space_id = current_setting('t.w')::uuid;
SELECT pg_temp.account('another home space, without roles', 8, 'fixture-075 other member');
SELECT pg_temp.holds('nobody signed in calls the function', NOT has_function_privilege('anon', 'private.join_home_space()', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'private.join_home_space()', 'EXECUTE'));
\o

SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name || (CASE WHEN ok THEN '' ELSE ' -> ' || coalesce(got, 'null') END) FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END)
FROM pg_temp.results;
ROLLBACK;
