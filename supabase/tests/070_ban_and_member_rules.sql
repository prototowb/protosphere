-- Regression suite for migration 070 (banning, removing and changing members).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 070,
-- then acts as real `anon` / `authenticated` users (forged request.jwt.claims).
--
-- Local stack:
--
--   docker cp supabase/migrations/070_ban_and_member_rules.sql supabase_db_protocode-chat:/tmp/070.sql
--   docker cp supabase/tests/070_ban_and_member_rules.sql      supabase_db_protocode-chat:/tmp/t070.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t070.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where it is already applied,
-- drop the \i line. Anywhere other than a local stack, run it only as a
-- rolled-back dry run.
--
-- Requires three profiles. The expectations are those with 071.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

\i /tmp/070.sql

CREATE TABLE pg_temp.results (name text, ok boolean, got text);

-- ── Fixtures (as postgres, all rolled back) ────────────────────────────────
-- O owns the public space S. A acts, T is the target; cast_as() gives both a new
-- standing before each group. N is another space of O. {b} is a role of S with
-- "Ban Members" (bit 25) only.
SELECT NULL FROM set_config('t.o', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.a', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id OFFSET 1 LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.t', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id OFFSET 2 LIMIT 1), ''), true);
DO $$
BEGIN
  IF current_setting('t.o') = '' OR current_setting('t.a') = '' OR current_setting('t.t') = '' THEN
    RAISE EXCEPTION 'fixtures: need three profiles';
  END IF;
END $$;
SELECT NULL FROM (VALUES ('s', 'a001'), ('n', 'a002'), ('b', 'b001')) AS v(k, n),
  LATERAL set_config('t.' || v.k, '00000000-0000-0000-0000-00000233' || v.n, true);
INSERT INTO servers (id, name, description, owner_id, visibility) VALUES
  (current_setting('t.s')::uuid, 'fixture-070', 'd', current_setting('t.o')::uuid, 'public'),
  (current_setting('t.n')::uuid, 'fixture-070 other', 'd', current_setting('t.o')::uuid, 'public');
INSERT INTO roles (id, server_id, name, permissions) VALUES (current_setting('t.b')::uuid, current_setting('t.s')::uuid, 'Bans', 33554432);

-- cast_as: O is the owner again, nobody is banned, A and T get these roles in S.
-- '+' adds the role with "Ban Members", NULL leaves them outside.
CREATE FUNCTION pg_temp.cast_as(a text, t text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE s uuid := current_setting('t.s')::uuid; r record;
BEGIN
  DELETE FROM bans WHERE server_id = s;
  DELETE FROM members WHERE server_id = s;
  INSERT INTO members (server_id, user_id, role) VALUES (s, current_setting('t.o')::uuid, 'owner');
  FOR r IN SELECT current_setting('t.a')::uuid AS id, a AS role UNION ALL SELECT current_setting('t.t')::uuid, t LOOP
    CONTINUE WHEN r.role IS NULL;
    INSERT INTO members (server_id, user_id, role) VALUES (s, r.id, rtrim(r.role, '+'));
    IF r.role LIKE '%+' THEN INSERT INTO user_roles (user_id, role_id) VALUES (r.id, current_setting('t.b')::uuid); END IF;
  END LOOP;
END $$;

-- step: run a statement as o, a, t or anon and compare the outcome: the number
-- of rows, or the SQLSTATE of the refusal. Accepted changes stay. In stmt, {s}
-- {n} are the spaces, {b} the role, {o} {a} {t} the people, {code} the invite
-- code of S.
CREATE FUNCTION pg_temp.fill(stmt text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE k text;
BEGIN
  FOREACH k IN ARRAY ARRAY['s', 'n', 'b', 'o', 'a', 't'] LOOP
    stmt := replace(stmt, '{' || k || '}', quote_literal(current_setting('t.' || k)));
  END LOOP;
  RETURN replace(stmt, '{code}', quote_nullable((SELECT code FROM space_invite_codes WHERE server_id = current_setting('t.s')::uuid)));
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

-- ── Banning: who and whom ───────────────────────────────────────────────────
SELECT pg_temp.cast_as('member', 'member');
SELECT pg_temp.step('a member bans a member', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {a}, 'r')$q$, '42501');
SELECT pg_temp.holds('a member bans a member: no ban, nothing removed', $q$(SELECT count(*) = 0 FROM bans WHERE server_id = {s}) AND (SELECT count(*) = 1 FROM members WHERE server_id = {s} AND user_id = {t})$q$);
SELECT pg_temp.cast_as('moderator', 'member');
SELECT pg_temp.step('a moderator bans a member', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {a}, 'r')$q$, '42501');
SELECT pg_temp.holds('a moderator bans a member: no ban, nothing removed', $q$(SELECT count(*) = 0 FROM bans WHERE server_id = {s}) AND (SELECT count(*) = 1 FROM members WHERE server_id = {s} AND user_id = {t})$q$);
SELECT pg_temp.cast_as('admin', 'member');
SELECT pg_temp.step('an admin bans a member', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {a}, 'r')$q$, '1');
SELECT pg_temp.holds('an admin bans a member: the membership is gone', $q$(SELECT count(*) = 0 FROM members WHERE server_id = {s} AND user_id = {t})$q$);
SELECT pg_temp.cast_as('admin', 'moderator');
SELECT pg_temp.step('an admin bans a moderator', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {a}, 'r')$q$, '1');
SELECT pg_temp.holds('an admin bans a moderator: the membership is gone', $q$(SELECT count(*) = 0 FROM members WHERE server_id = {s} AND user_id = {t})$q$);
SELECT pg_temp.cast_as('member+', 'member');
SELECT pg_temp.step('a member with Ban Members bans a member', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {a}, 'r')$q$, '1');
SELECT pg_temp.holds('a member with Ban Members bans a member: the membership is gone', $q$(SELECT count(*) = 0 FROM members WHERE server_id = {s} AND user_id = {t})$q$);
SELECT pg_temp.cast_as('moderator+', 'member');
SELECT pg_temp.step('a moderator with Ban Members bans a member', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {a}, 'r')$q$, '1');
SELECT pg_temp.holds('a moderator with Ban Members bans a member: the membership is gone', $q$(SELECT count(*) = 0 FROM members WHERE server_id = {s} AND user_id = {t})$q$);
SELECT pg_temp.cast_as('member+', 'moderator');
SELECT pg_temp.step('a member with Ban Members bans a moderator', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {a}, 'r')$q$, '1');
SELECT pg_temp.holds('a member with Ban Members bans a moderator: the membership is gone', $q$(SELECT count(*) = 0 FROM members WHERE server_id = {s} AND user_id = {t})$q$);
SELECT pg_temp.cast_as('admin', 'admin');
SELECT pg_temp.step('an admin bans an admin', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {a}, 'r')$q$, '42501');
SELECT pg_temp.holds('an admin bans an admin: no ban, nothing removed', $q$(SELECT count(*) = 0 FROM bans WHERE server_id = {s}) AND (SELECT count(*) = 1 FROM members WHERE server_id = {s} AND user_id = {t})$q$);
SELECT pg_temp.cast_as('admin', 'member+');
SELECT pg_temp.step('an admin bans somebody with Ban Members', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {a}, 'r')$q$, '42501');
SELECT pg_temp.holds('an admin bans somebody with Ban Members: no ban, nothing removed', $q$(SELECT count(*) = 0 FROM bans WHERE server_id = {s}) AND (SELECT count(*) = 1 FROM members WHERE server_id = {s} AND user_id = {t})$q$);
SELECT pg_temp.cast_as('member+', 'admin');
SELECT pg_temp.step('Ban Members bans an admin', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {a}, 'r')$q$, '42501');
SELECT pg_temp.holds('Ban Members bans an admin: no ban, nothing removed', $q$(SELECT count(*) = 0 FROM bans WHERE server_id = {s}) AND (SELECT count(*) = 1 FROM members WHERE server_id = {s} AND user_id = {t})$q$);
SELECT pg_temp.cast_as(NULL, 'member');
SELECT pg_temp.step('somebody outside the space bans a member', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {a}, 'r')$q$, '42501');
SELECT pg_temp.holds('somebody outside the space bans a member: no ban, nothing removed', $q$(SELECT count(*) = 0 FROM bans WHERE server_id = {s}) AND (SELECT count(*) = 1 FROM members WHERE server_id = {s} AND user_id = {t})$q$);
SELECT pg_temp.cast_as('admin', NULL);
SELECT pg_temp.step('an admin bans somebody who is not a member', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {a}, 'r')$q$, '1');
SELECT pg_temp.holds('an admin bans somebody who is not a member: the membership is gone', $q$(SELECT count(*) = 0 FROM members WHERE server_id = {s} AND user_id = {t})$q$);
SELECT pg_temp.cast_as('admin', 'admin+');
SELECT pg_temp.step('the owner bans an admin', 'o', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {o}, 'r')$q$, '1');
SELECT pg_temp.holds('the owner bans an admin: membership and roles are gone', $q$(SELECT count(*) = 0 FROM members WHERE server_id = {s} AND user_id = {t}) AND (SELECT count(*) = 0 FROM user_roles WHERE user_id = {t} AND role_id = {b})$q$);
SELECT pg_temp.holds('the ban names who and why', $q$(SELECT banned_by = {o} AND reason = 'r' FROM bans WHERE server_id = {s} AND user_id = {t})$q$);
SELECT pg_temp.step('an admin bans the owner', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {o}, {a}, 'r')$q$, '42501');
SELECT pg_temp.step('an admin bans themselves', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {a}, {a}, 'r')$q$, '42501');
SELECT pg_temp.step('the owner bans themselves', 'o', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {o}, {o}, 'r')$q$, '42501');
SELECT pg_temp.holds('owner and admin are still members', $q$(SELECT count(*) = 2 FROM members WHERE server_id = {s})$q$);
SELECT pg_temp.cast_as('admin', 'member');
SELECT pg_temp.step('an admin bans in the name of somebody else', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {o}, 'r')$q$, '42501');
SELECT pg_temp.step('an admin of one space bans in another', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by) VALUES ({n}, {t}, {a})$q$, '42501');
SELECT pg_temp.step('signed out: bans', 'anon', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {a}, 'r')$q$, '42501');

-- ── After a ban ─────────────────────────────────────────────────────────────
SELECT pg_temp.step('an admin bans', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by, reason) VALUES ({s}, {t}, {a}, 'r')$q$, '1');
SELECT pg_temp.step('comes back directly', 't', $q$INSERT INTO members (server_id, user_id, role) VALUES ({s}, {t}, 'member')$q$, '42501');
SELECT pg_temp.step('comes back with the code', 't', $q$SELECT join_space({code})$q$, '42501');
SELECT pg_temp.step('lifts their own ban', 't', $q$DELETE FROM bans WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.step('changes the ban', 'a', $q$UPDATE bans SET reason = 'x' WHERE server_id = {s}$q$, '0');
SELECT pg_temp.step('an admin lifts the ban', 'a', $q$DELETE FROM bans WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.step('comes back after that', 't', $q$SELECT join_space({code})$q$, '1');
SELECT pg_temp.holds('as a plain member', $q$(SELECT role = 'member' FROM members WHERE server_id = {s} AND user_id = {t})$q$);

-- ── Removing members ────────────────────────────────────────────────────────
SELECT pg_temp.cast_as('member', 'member');
SELECT pg_temp.step('a member removes a member', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('moderator', 'member');
SELECT pg_temp.step('a moderator removes a member', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.cast_as('member+', 'member');
SELECT pg_temp.step('Ban Members alone removes a member', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('admin', 'member');
SELECT pg_temp.step('an admin removes a member', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.cast_as('admin', 'moderator');
SELECT pg_temp.step('an admin removes a moderator', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.cast_as('admin', 'admin');
SELECT pg_temp.step('an admin removes an admin', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('admin', 'member+');
SELECT pg_temp.step('an admin removes somebody with Ban Members', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.step('an admin removes the owner', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {o}$q$, '0');
SELECT pg_temp.step('an admin removes everybody', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id <> {a}$q$, '0');
SELECT pg_temp.step('signed out: removes a member', 'anon', $q$DELETE FROM members WHERE server_id = {s}$q$, '0');
SELECT pg_temp.cast_as('admin', 'admin');
SELECT pg_temp.step('the owner removes an admin', 'o', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.step('an admin leaves', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {a}$q$, '1');
SELECT pg_temp.cast_as('member', 'member');
SELECT pg_temp.step('a member leaves', 't', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.step('the owner leaves', 'o', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {o}$q$, '1');

-- ── Changing roles ──────────────────────────────────────────────────────────
SELECT pg_temp.cast_as('member', 'member');
SELECT pg_temp.step('a member changes a role', 'a', $q$UPDATE members SET role = 'moderator' WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('moderator', 'member');
SELECT pg_temp.step('a moderator changes a role', 'a', $q$UPDATE members SET role = 'moderator' WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('admin', 'member');
SELECT pg_temp.step('an admin makes a member a moderator', 'a', $q$UPDATE members SET role = 'moderator' WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.cast_as('admin', 'moderator');
SELECT pg_temp.step('an admin makes a moderator an admin', 'a', $q$UPDATE members SET role = 'admin' WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.cast_as('admin', 'admin');
SELECT pg_temp.step('an admin demotes an admin', 'a', $q$UPDATE members SET role = 'member' WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('admin', 'member+');
SELECT pg_temp.step('an admin changes somebody with Ban Members', 'a', $q$UPDATE members SET role = 'moderator' WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.step('an admin demotes the owner', 'a', $q$UPDATE members SET role = 'member' WHERE server_id = {s} AND user_id = {o}$q$, '0');
SELECT pg_temp.step('an admin changes their own role', 'a', $q$UPDATE members SET role = 'member' WHERE server_id = {s} AND user_id = {a}$q$, '0');
SELECT pg_temp.step('the owner changes their own role', 'o', $q$UPDATE members SET role = 'member' WHERE server_id = {s} AND user_id = {o}$q$, '0');
SELECT pg_temp.cast_as('admin', 'admin');
SELECT pg_temp.step('the owner demotes an admin', 'o', $q$UPDATE members SET role = 'member' WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.step('an admin moves a member to a space they do not run', 'a', $q$UPDATE members SET server_id = {n} WHERE server_id = {s} AND user_id = {t}$q$, '42501');
SELECT pg_temp.step('signed out: changes a role', 'anon', $q$UPDATE members SET role = 'admin' WHERE server_id = {s} AND user_id = {t}$q$, '42501');

-- ── Grants ──────────────────────────────────────────────────────────────────
SELECT pg_temp.holds('the helpers are closed to signed-out visitors', $q$NOT has_function_privilege('anon', 'private.can_ban(uuid, uuid)', 'EXECUTE') AND NOT has_function_privilege('anon', 'private.can_act_on_member(uuid, uuid, uuid)', 'EXECUTE')$q$);
SELECT pg_temp.holds('nobody calls the trigger function', $q$NOT has_function_privilege('authenticated', 'private.remove_banned_member()', 'EXECUTE')$q$);
\o

SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name || (CASE WHEN ok THEN '' ELSE ' -> ' || coalesce(got, 'null') END) FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END)
FROM pg_temp.results;
ROLLBACK;
