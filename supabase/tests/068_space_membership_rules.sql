-- Regression suite for migrations 068 (roles, invite codes, ownership) and 069
-- (profile fields without an account).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies both,
-- then acts as real `anon` / `authenticated` users (forged request.jwt.claims).
--
-- Local stack:
--
--   docker cp supabase/migrations/068_space_membership_rules.sql supabase_db_protocode-chat:/tmp/068.sql
--   docker cp supabase/migrations/069_public_profile_fields.sql  supabase_db_protocode-chat:/tmp/069.sql
--   docker cp supabase/tests/068_space_membership_rules.sql      supabase_db_protocode-chat:/tmp/t068.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t068.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where they are already
-- applied, drop the \i lines. Anywhere other than a local stack, run it only as
-- a rolled-back dry run.
--
-- Requires a database at 067 or later with at least two profiles.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

\i /tmp/068.sql
\i /tmp/069.sql

CREATE TABLE pg_temp.results (name text, ok boolean, got text);

-- ── Fixtures (as postgres, all rolled back) ────────────────────────────────
-- O owns four spaces: U public, R restricted, P private, and B where X is
-- banned. X starts outside all of them. M is a role with Manage Messages in U,
-- G one with Manage Space in R.
SELECT NULL FROM set_config('t.o', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.x', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id OFFSET 1 LIMIT 1), ''), true);
DO $$
BEGIN
  IF current_setting('t.o') = '' OR current_setting('t.x') = '' THEN
    RAISE EXCEPTION 'fixtures: need two profiles';
  END IF;
END $$;
SELECT NULL FROM (VALUES ('u', 'a001'), ('r', 'a002'), ('p', 'a003'), ('b', 'a004'), ('n', 'a005'), ('m', 'b001'), ('g', 'b002')) AS v(k, n),
  LATERAL set_config('t.' || v.k, '00000000-0000-0000-0000-00000230' || v.n, true);
INSERT INTO servers (id, name, description, owner_id, visibility) VALUES
  (current_setting('t.u')::uuid, 'fixture-068 public', 'd', current_setting('t.o')::uuid, 'public'),
  (current_setting('t.r')::uuid, 'fixture-068 restricted', 'd', current_setting('t.o')::uuid, 'restricted'),
  (current_setting('t.p')::uuid, 'fixture-068 private', 'd', current_setting('t.o')::uuid, 'private'),
  (current_setting('t.b')::uuid, 'fixture-068 banned', 'd', current_setting('t.o')::uuid, 'public');
INSERT INTO members (server_id, user_id, role)
SELECT current_setting('t.' || k)::uuid, current_setting('t.o')::uuid, 'owner' FROM unnest(ARRAY['u', 'r', 'p', 'b']) k;
INSERT INTO bans (server_id, user_id, banned_by) VALUES (current_setting('t.b')::uuid, current_setting('t.x')::uuid, current_setting('t.o')::uuid);
INSERT INTO roles (id, server_id, name, permissions) VALUES
  (current_setting('t.m')::uuid, current_setting('t.u')::uuid, 'Mod', 1048576),
  (current_setting('t.g')::uuid, current_setting('t.r')::uuid, 'Manager', 1);

-- step: run a statement as o, x or anon and compare the outcome: the number of
-- rows, or the SQLSTATE of the refusal. Accepted changes stay. In stmt, {u} {r}
-- {p} {b} {n} are the spaces, {m} {g} the roles, {o} {x} the users, and {cu}
-- {cr} {cp} {cb} the current invite codes.
CREATE FUNCTION pg_temp.fill(stmt text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE k text;
BEGIN
  FOREACH k IN ARRAY ARRAY['u', 'r', 'p', 'b', 'n', 'm', 'g', 'o', 'x'] LOOP
    stmt := replace(stmt, '{' || k || '}', quote_literal(current_setting('t.' || k)));
  END LOOP;
  FOREACH k IN ARRAY ARRAY['u', 'r', 'p', 'b'] LOOP
    stmt := replace(stmt, '{c' || k || '}', quote_nullable((SELECT code FROM space_invite_codes WHERE server_id = current_setting('t.' || k)::uuid)));
  END LOOP;
  RETURN stmt;
END $$;
CREATE FUNCTION pg_temp.step(name text, who text, stmt text, want text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE n int; got text; r text := CASE who WHEN 'anon' THEN 'anon' ELSE 'authenticated' END;
BEGIN
  PERFORM set_config('request.jwt.claims', json_strip_nulls(json_build_object(
    'sub', CASE WHEN who <> 'anon' THEN current_setting('t.' || who) END, 'role', r))::text, true);
  stmt := pg_temp.fill(stmt);
  BEGIN
    EXECUTE format('SET LOCAL ROLE %I', r);
    EXECUTE stmt;
    GET DIAGNOSTICS n = ROW_COUNT;
    got := n::text;
  EXCEPTION WHEN OTHERS THEN got := SQLSTATE;
  END;
  RESET ROLE;
  INSERT INTO pg_temp.results VALUES (format('%s: %s [%s]', who, name, want), got = want, got);
END $$;
-- holds: a plain fact, read as postgres.
CREATE FUNCTION pg_temp.holds(name text, expr text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r boolean;
BEGIN
  EXECUTE 'SELECT (' || pg_temp.fill(expr) || ')' INTO r;
  INSERT INTO pg_temp.results VALUES (name, coalesce(r, false), r::text);
END $$;
\o /dev/null

-- ── Invite codes ────────────────────────────────────────────────────────────
SELECT pg_temp.holds('every space has a code, all different', $q$(SELECT count(*) = (SELECT count(*) FROM servers) FROM space_invite_codes)$q$);
SELECT pg_temp.holds('new codes have 12 characters', $q$({cu} ~ '^[0-9a-f]{12}$')$q$);
SELECT pg_temp.holds('the space itself carries no code', $q$(SELECT count(*) = 0 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'servers' AND column_name = 'invite_code')$q$);
SELECT pg_temp.step('reads the restricted space', 'x', $q$SELECT 1 FROM servers WHERE id = {r}$q$, '1');
SELECT pg_temp.step('reads the private space', 'x', $q$SELECT 1 FROM servers WHERE id = {p}$q$, '0');
SELECT pg_temp.step('reads the codes of spaces they are not in', 'x', $q$SELECT 1 FROM space_invite_codes WHERE server_id IN ({u}, {r}, {p}, {b})$q$, '0');
SELECT pg_temp.step('reads the codes as a member', 'o', $q$SELECT 1 FROM space_invite_codes WHERE server_id IN ({u}, {r}, {p}, {b})$q$, '4');
SELECT pg_temp.step('reads codes', 'anon', $q$SELECT 1 FROM space_invite_codes$q$, '42501');
SELECT pg_temp.step('writes a code', 'o', $q$UPDATE space_invite_codes SET code = 'mine' WHERE server_id = {r}$q$, '42501');
SELECT pg_temp.step('adds a code', 'o', $q$INSERT INTO space_invite_codes (server_id, code) VALUES ({r}, 'mine')$q$, '42501');
SELECT pg_temp.step('looks up an invitation', 'x', $q$SELECT 1 FROM get_space_by_invite({cp}) WHERE name = 'fixture-068 private' AND member_count = 1$q$, '1');
SELECT pg_temp.step('looks up an unknown code', 'x', $q$SELECT 1 FROM get_space_by_invite('unknown')$q$, '0');
SELECT pg_temp.step('looks up an invitation', 'anon', $q$SELECT 1 FROM get_space_by_invite({cp})$q$, '42501');

-- ── Joining ─────────────────────────────────────────────────────────────────
SELECT pg_temp.step('joins the public space', 'x', $q$INSERT INTO members (server_id, user_id, role) VALUES ({u}, {x}, 'member')$q$, '1');
SELECT pg_temp.step('joins the restricted space without a code', 'x', $q$INSERT INTO members (server_id, user_id, role) VALUES ({r}, {x}, 'member')$q$, '42501');
SELECT pg_temp.step('joins the private space without a code', 'x', $q$INSERT INTO members (server_id, user_id, role) VALUES ({p}, {x}, 'member')$q$, '42501');
SELECT pg_temp.step('joins with a wrong code', 'x', $q$SELECT join_space('unknown')$q$, 'P0002');
SELECT pg_temp.step('joins without a code', 'x', $q$SELECT join_space(NULL)$q$, 'P0002');
SELECT pg_temp.step('joins with a code', 'anon', $q$SELECT join_space({cr})$q$, '42501');
SELECT pg_temp.step('joins the restricted space with its code', 'x', $q$SELECT join_space({cr})$q$, '1');
SELECT pg_temp.step('joins it again', 'x', $q$SELECT join_space({cr})$q$, '1');
SELECT pg_temp.step('joins the private space with its code', 'x', $q$SELECT join_space({cp})$q$, '1');
SELECT pg_temp.holds('and is a plain member of both', $q$(SELECT count(*) = 2 AND bool_and(role = 'member') FROM members WHERE user_id = {x} AND server_id IN ({r}, {p}))$q$);
SELECT pg_temp.step('joins the space they are banned from', 'x', $q$SELECT join_space({cb})$q$, '42501');
SELECT pg_temp.step('joins it without a code', 'x', $q$INSERT INTO members (server_id, user_id, role) VALUES ({b}, {x}, 'member')$q$, '42501');
SELECT pg_temp.step('reads the code as a new member', 'x', $q$SELECT 1 FROM space_invite_codes WHERE server_id = {r}$q$, '1');

-- ── A new code ──────────────────────────────────────────────────────────────
SELECT set_config('t.old', (SELECT code FROM space_invite_codes WHERE server_id = current_setting('t.r')::uuid), true);
SELECT pg_temp.step('replaces the code without the permission', 'x', $q$SELECT regenerate_space_invite({r})$q$, '42501');
SELECT pg_temp.step('replaces the code as the owner', 'o', $q$SELECT regenerate_space_invite({r})$q$, '1');
SELECT pg_temp.holds('the old code is gone', $q$(SELECT count(*) = 0 FROM space_invite_codes WHERE code = current_setting('t.old'))$q$);
INSERT INTO user_roles (user_id, role_id) VALUES (current_setting('t.x')::uuid, current_setting('t.g')::uuid);
SELECT pg_temp.step('replaces the code with Manage Space', 'x', $q$SELECT regenerate_space_invite({r})$q$, '1');
SELECT pg_temp.step('replaces a code', 'anon', $q$SELECT regenerate_space_invite({r})$q$, '42501');

-- ── Roles end with the membership ───────────────────────────────────────────
INSERT INTO user_roles (user_id, role_id) VALUES (current_setting('t.x')::uuid, current_setting('t.m')::uuid);
SELECT pg_temp.holds('a member has the permission of the role', $q$private.user_has_permission({u}, {x}, 1048576)$q$);
SELECT pg_temp.step('removes the member', 'o', $q$DELETE FROM members WHERE server_id = {u} AND user_id = {x}$q$, '1');
SELECT pg_temp.holds('the permission is gone', $q$NOT private.user_has_permission({u}, {x}, 1048576)$q$);
SELECT pg_temp.step('comes back', 'x', $q$SELECT join_space({cu})$q$, '1');
SELECT pg_temp.holds('without the role', $q$NOT private.user_has_permission({u}, {x}, 1048576) AND NOT EXISTS (SELECT 1 FROM user_roles WHERE user_id = {x} AND role_id = {m})$q$);
SELECT pg_temp.holds('roles in other spaces are untouched', $q$private.user_has_permission({r}, {x}, 1)$q$);
SELECT pg_temp.step('leaves by themselves', 'x', $q$DELETE FROM members WHERE server_id = {r} AND user_id = {x}$q$, '1');
INSERT INTO user_roles (user_id, role_id) VALUES (current_setting('t.x')::uuid, current_setting('t.g')::uuid);
SELECT pg_temp.holds('a role without membership counts for nothing', $q$NOT private.user_has_permission({r}, {x}, 1)$q$);
SELECT pg_temp.step('changes the space with it', 'x', $q$UPDATE servers SET name = 'no' WHERE id = {r}$q$, '0');

-- ── Creating a private space, as the app does it ────────────────────────────
SELECT pg_temp.step('creates it and reads it back', 'x', $q$INSERT INTO servers (id, name, owner_id, visibility) VALUES ({n}, 'fixture-068 new', {x}, 'private') RETURNING *$q$, '1');
SELECT pg_temp.step('becomes its owner', 'x', $q$INSERT INTO members (server_id, user_id, role) VALUES ({n}, {x}, 'owner')$q$, '1');
SELECT pg_temp.step('reads its code', 'x', $q$SELECT 1 FROM space_invite_codes WHERE server_id = {n}$q$, '1');
SELECT pg_temp.step('cannot see it from outside', 'o', $q$SELECT 1 FROM servers WHERE id = {n}$q$, '0');
SELECT pg_temp.step('deletes it', 'x', $q$DELETE FROM servers WHERE id = {n}$q$, '1');
SELECT pg_temp.holds('its code is gone too', $q$(SELECT count(*) = 0 FROM space_invite_codes WHERE server_id = {n})$q$);

-- ── A community without an owner ────────────────────────────────────────────
CREATE FUNCTION pg_temp.sign_up(n int) RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO auth.users (instance_id, id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  VALUES ('00000000-0000-0000-0000-000000000000', ('00000000-0000-0000-0000-00000230f00' || n)::uuid, 'authenticated', 'authenticated',
    'suite-068-' || n || '@example.test', '{}', json_build_object('username', 'suite_068_' || n)::jsonb, now(), now())
  RETURNING id $$;
UPDATE community_settings SET owner_id = NULL, setup_complete = true;
SELECT pg_temp.sign_up(1);
SELECT pg_temp.holds('a new account doesn''t take over a community that is set up', $q$(SELECT owner_id IS NULL FROM community_settings)$q$);
UPDATE community_settings SET setup_complete = false;
SELECT pg_temp.sign_up(2);
SELECT pg_temp.holds('during the setup it becomes the owner', $q$(SELECT owner_id::text LIKE '%f002' FROM community_settings)$q$);
SELECT pg_temp.sign_up(3);
SELECT pg_temp.holds('and stays it', $q$(SELECT owner_id::text LIKE '%f002' FROM community_settings)$q$);

-- ── Profiles without an account ─────────────────────────────────────────────
SELECT pg_temp.step('reads name and picture', 'anon', $q$SELECT id, username, display_name, avatar_url FROM profiles WHERE id = {o}$q$, '1');
SELECT pg_temp.step('reads ' || c, 'anon', format('SELECT %I FROM profiles', c), '42501')
FROM unnest(ARRAY['bio', 'location', 'pronouns', 'website', 'status', 'status_text', 'account_status', 'profile_page', 'meta_points', 'created_at']) c;
SELECT pg_temp.step('reads everything', 'anon', $q$SELECT * FROM profiles$q$, '42501');
SELECT pg_temp.step('reads a whole profile', 'x', $q$SELECT * FROM profiles WHERE id = {o}$q$, '1');
SELECT pg_temp.step('changes and reads back their own', 'x', $q$UPDATE profiles SET bio = 'x' WHERE id = {x} RETURNING *$q$, '1');
SELECT pg_temp.holds('no other column is open to signed-out visitors', $q$(SELECT count(*) = 4 FROM information_schema.column_privileges
  WHERE grantee IN ('anon', 'PUBLIC') AND table_schema = 'public' AND table_name = 'profiles' AND privilege_type = 'SELECT')$q$);
\o

SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name || (CASE WHEN ok THEN '' ELSE ' -> ' || coalesce(got, 'null') END) FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END)
FROM pg_temp.results;
ROLLBACK;
