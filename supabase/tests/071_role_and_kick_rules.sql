-- Regression suite for migration 071 (roles, kicking, changing memberships).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 071,
-- then acts as real `anon` / `authenticated` users (forged request.jwt.claims).
--
-- Local stack:
--
--   docker cp supabase/migrations/071_role_and_kick_rules.sql supabase_db_protocode-chat:/tmp/071.sql
--   docker cp supabase/tests/071_role_and_kick_rules.sql      supabase_db_protocode-chat:/tmp/t071.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t071.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where it is already applied,
-- drop the \i line. Anywhere other than a local stack, run it only as a
-- rolled-back dry run.
--
-- Requires a database at 070 with at least three profiles.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

\i /tmp/071.sql

CREATE TABLE pg_temp.results (name text, ok boolean, got text);

-- ── Fixtures (as postgres, all rolled back) ────────────────────────────────
-- O owns the public space S. A acts, T is the target; cast_as() gives both a new
-- standing before each group. N is another space of O, T is a member there.
SELECT NULL FROM set_config('t.o', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.a', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id OFFSET 1 LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.t', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id OFFSET 2 LIMIT 1), ''), true);
DO $$
BEGIN
  IF current_setting('t.o') = '' OR current_setting('t.a') = '' OR current_setting('t.t') = '' THEN
    RAISE EXCEPTION 'fixtures: need three profiles';
  END IF;
END $$;
SELECT NULL FROM (VALUES ('s', 'a001'), ('n', 'a002'), ('nr', 'c001'), ('y', 'b0ff'),
  ('r', 'b001'), ('k', 'b002'), ('b', 'b003'), ('d', 'b004'), ('m', 'b005'), ('p', 'b006')) AS v(k, n),
  LATERAL set_config('t.' || v.k, '00000000-0000-0000-0000-00000234' || v.n, true);
INSERT INTO servers (id, name, description, owner_id, visibility) VALUES
  (current_setting('t.s')::uuid, 'fixture-071', 'd', current_setting('t.o')::uuid, 'public'),
  (current_setting('t.n')::uuid, 'fixture-071 other', 'd', current_setting('t.o')::uuid, 'public');
INSERT INTO members (server_id, user_id, role) VALUES (current_setting('t.n')::uuid, current_setting('t.t')::uuid, 'member');
INSERT INTO roles (id, server_id, name, permissions) VALUES (current_setting('t.nr')::uuid, current_setting('t.n')::uuid, 'Elsewhere', 0);

-- cast_as: S gets its roles back, O is the owner again (and holds "d"), A and T
-- get this standing: a base role, then a letter for each role of the space.
-- NULL leaves them outside.
--   r "Manage Roles"   k "Kick Members"   b "Ban Members"   d "Administrator"
--   m what every member has               p "Publish Boards"
-- "y" is a system role without permissions.
CREATE FUNCTION pg_temp.cast_as(a text, t text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE s uuid := current_setting('t.s')::uuid; r record; l text;
BEGIN
  DELETE FROM bans WHERE server_id = s;
  DELETE FROM members WHERE server_id = s;
  DELETE FROM roles WHERE server_id = s;
  INSERT INTO roles (id, server_id, name, permissions, is_system)
  SELECT current_setting('t.' || v.k)::uuid, s, 'role ' || v.k, v.p, v.k = 'y'
  FROM (VALUES ('r', 2), ('k', 16777216), ('b', 33554432), ('d', 1099511627776), ('m', 4297523456), ('p', 68719476736), ('y', 0)) AS v(k, p);
  INSERT INTO members (server_id, user_id, role) VALUES (s, current_setting('t.o')::uuid, 'owner');
  INSERT INTO user_roles (user_id, role_id) VALUES (current_setting('t.o')::uuid, current_setting('t.d')::uuid);
  FOR r IN SELECT current_setting('t.a')::uuid AS id, a AS role UNION ALL SELECT current_setting('t.t')::uuid, t LOOP
    CONTINUE WHEN r.role IS NULL;
    INSERT INTO members (server_id, user_id, role) VALUES (s, r.id, split_part(r.role, ' ', 1));
    FOREACH l IN ARRAY regexp_split_to_array(split_part(r.role, ' ', 2), '') LOOP
      CONTINUE WHEN l = '';
      INSERT INTO user_roles (user_id, role_id) VALUES (r.id, current_setting('t.' || l)::uuid);
    END LOOP;
  END LOOP;
END $$;

-- step: run a statement as o, a, t or anon and compare the outcome: the number
-- of rows, or the SQLSTATE of the refusal. Accepted changes stay. In stmt, {s}
-- {n} are the spaces, {nr} a role of N, the other letters the roles and people.
CREATE FUNCTION pg_temp.fill(stmt text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE k text;
BEGIN
  FOREACH k IN ARRAY ARRAY['s', 'n', 'nr', 'y', 'r', 'k', 'b', 'd', 'm', 'p', 'o', 'a', 't'] LOOP
    stmt := replace(stmt, '{' || k || '}', quote_literal(current_setting('t.' || k)));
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

-- ── Making and changing roles ─────────────────────────────────────────────────
SELECT pg_temp.cast_as('member r', 'member');
SELECT pg_temp.step('Manage Roles makes a role without permissions', 'a', $q$INSERT INTO roles (server_id, name, permissions) VALUES ({s}, 'new ' || gen_random_uuid(), 0)$q$, '1');
SELECT pg_temp.step('Manage Roles makes a role with what every member has and Manage Roles', 'a', $q$INSERT INTO roles (server_id, name, permissions) VALUES ({s}, 'new ' || gen_random_uuid(), 4297523456 | 2)$q$, '1');
SELECT pg_temp.step('Manage Roles makes an administrator role', 'a', $q$INSERT INTO roles (server_id, name, permissions) VALUES ({s}, 'new ' || gen_random_uuid(), 1099511627776)$q$, '42501');
SELECT pg_temp.step('Manage Roles makes a role with Kick Members', 'a', $q$INSERT INTO roles (server_id, name, permissions) VALUES ({s}, 'new ' || gen_random_uuid(), 16777216)$q$, '42501');
SELECT pg_temp.step('Manage Roles makes a role that is only partly covered', 'a', $q$INSERT INTO roles (server_id, name, permissions) VALUES ({s}, 'new ' || gen_random_uuid(), 2 | 16777216)$q$, '42501');
SELECT pg_temp.step('Manage Roles makes a role with every bit', 'a', $q$INSERT INTO roles (server_id, name, permissions) VALUES ({s}, 'new ' || gen_random_uuid(), -1)$q$, '42501');
SELECT pg_temp.step('Manage Roles makes a system role', 'a', $q$INSERT INTO roles (server_id, name, permissions, is_system) VALUES ({s}, 'new ' || gen_random_uuid(), 0, true)$q$, '42501');
SELECT pg_temp.step('Manage Roles makes a role in another space', 'a', $q$INSERT INTO roles (server_id, name, permissions) VALUES ({n}, 'new ' || gen_random_uuid(), 0)$q$, '42501');
SELECT pg_temp.step('Manage Roles adds Administrator to their own role', 'a', $q$UPDATE roles SET permissions = permissions | 1099511627776 WHERE id = {r}$q$, '42501');
SELECT pg_temp.step('Manage Roles adds Kick Members to a role', 'a', $q$UPDATE roles SET permissions = permissions | 16777216 WHERE id = {m}$q$, '42501');
SELECT pg_temp.step('Manage Roles renames their own role', 'a', $q$UPDATE roles SET name = 'renamed' WHERE id = {r}$q$, '1');
SELECT pg_temp.step('Manage Roles turns a role into a system role', 'a', $q$UPDATE roles SET is_system = true WHERE id = {m}$q$, '42501');
SELECT pg_temp.step('Manage Roles moves a role to another space', 'a', $q$UPDATE roles SET server_id = {n} WHERE id = {m}$q$, '42501');
SELECT pg_temp.step('Manage Roles changes a role with more permissions', 'a', $q$UPDATE roles SET permissions = 0 WHERE id = {k}$q$, '0');
SELECT pg_temp.step('Manage Roles changes a role with Ban Members', 'a', $q$UPDATE roles SET permissions = 0 WHERE id = {b}$q$, '0');
SELECT pg_temp.step('Manage Roles changes a system role', 'a', $q$UPDATE roles SET name = 'x' WHERE id = {y}$q$, '0');
SELECT pg_temp.step('Manage Roles deletes a role with more permissions', 'a', $q$DELETE FROM roles WHERE id = {k}$q$, '0');
SELECT pg_temp.step('Manage Roles deletes the administrator role', 'a', $q$DELETE FROM roles WHERE id = {d}$q$, '0');
SELECT pg_temp.step('Manage Roles deletes a system role', 'a', $q$DELETE FROM roles WHERE id = {y}$q$, '0');
SELECT pg_temp.step('Manage Roles deletes a role within their reach', 'a', $q$DELETE FROM roles WHERE id = {m}$q$, '1');
SELECT pg_temp.cast_as('member rk', 'member');
SELECT pg_temp.step('Manage Roles and Kick Members, from two roles, make a role with both', 'a', $q$INSERT INTO roles (server_id, name, permissions) VALUES ({s}, 'new ' || gen_random_uuid(), 2 | 16777216)$q$, '1');
SELECT pg_temp.cast_as('member rb', 'member b');
SELECT pg_temp.step('Manage Roles and Ban Members make a role with Ban Members', 'a', $q$INSERT INTO roles (server_id, name, permissions) VALUES ({s}, 'new ' || gen_random_uuid(), 33554432)$q$, '1');
SELECT pg_temp.step('Manage Roles and Ban Members change a role with Ban Members', 'a', $q$UPDATE roles SET permissions = 0 WHERE id = {b}$q$, '0');
SELECT pg_temp.step('Manage Roles and Ban Members delete a role with Ban Members', 'a', $q$DELETE FROM roles WHERE id = {b}$q$, '0');
SELECT pg_temp.cast_as('member d', 'member');
SELECT pg_temp.step('an administrator makes an administrator role', 'a', $q$INSERT INTO roles (server_id, name, permissions) VALUES ({s}, 'new ' || gen_random_uuid(), 1099511627776)$q$, '1');
SELECT pg_temp.step('an administrator changes the administrator role', 'a', $q$UPDATE roles SET permissions = 0 WHERE id = {d}$q$, '0');
SELECT pg_temp.step('an administrator changes a role with Ban Members', 'a', $q$UPDATE roles SET permissions = 0 WHERE id = {b}$q$, '0');
SELECT pg_temp.step('an administrator changes a role with Publish Boards', 'a', $q$UPDATE roles SET permissions = 0 WHERE id = {p}$q$, '1');
SELECT pg_temp.step('an administrator makes a system role', 'a', $q$INSERT INTO roles (server_id, name, permissions, is_system) VALUES ({s}, 'new ' || gen_random_uuid(), 0, true)$q$, '42501');
SELECT pg_temp.cast_as('member k', 'member');
SELECT pg_temp.step('Kick Members makes a role', 'a', $q$INSERT INTO roles (server_id, name, permissions) VALUES ({s}, 'new ' || gen_random_uuid(), 0)$q$, '42501');
SELECT pg_temp.step('Kick Members changes a role', 'a', $q$UPDATE roles SET permissions = 0 WHERE id = {m}$q$, '0');
SELECT pg_temp.step('Kick Members deletes a role', 'a', $q$DELETE FROM roles WHERE id = {m}$q$, '0');
SELECT pg_temp.cast_as('moderator', 'member');
SELECT pg_temp.step('a moderator makes a role', 'a', $q$INSERT INTO roles (server_id, name, permissions) VALUES ({s}, 'new ' || gen_random_uuid(), 0)$q$, '42501');
SELECT pg_temp.step('a moderator changes a role', 'a', $q$UPDATE roles SET permissions = 0 WHERE id = {m}$q$, '0');
SELECT pg_temp.step('a moderator deletes a role', 'a', $q$DELETE FROM roles WHERE id = {m}$q$, '0');
SELECT pg_temp.cast_as('admin', 'member');
SELECT pg_temp.step('an admin without a role makes a role', 'a', $q$INSERT INTO roles (server_id, name, permissions) VALUES ({s}, 'new ' || gen_random_uuid(), 0)$q$, '42501');
SELECT pg_temp.step('an admin without a role changes a role', 'a', $q$UPDATE roles SET permissions = 0 WHERE id = {m}$q$, '0');
SELECT pg_temp.step('an admin without a role deletes a role', 'a', $q$DELETE FROM roles WHERE id = {m}$q$, '0');
SELECT pg_temp.cast_as(NULL, 'member');
INSERT INTO user_roles (user_id, role_id) VALUES (current_setting('t.a')::uuid, current_setting('t.d')::uuid);
SELECT pg_temp.step('a role without a membership makes a role', 'a', $q$INSERT INTO roles (server_id, name, permissions) VALUES ({s}, 'new ' || gen_random_uuid(), 0)$q$, '42501');
SELECT pg_temp.step('a role without a membership gives a role', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {m})$q$, '42501');
SELECT pg_temp.cast_as('member', 'member');
SELECT pg_temp.step('the owner makes the system roles', 'o', $q$INSERT INTO roles (server_id, name, permissions, is_default, is_system) VALUES ({s}, 'Owner', 1099511627776, false, true), ({s}, 'Member', 4297523456, true, true)$q$, '2');
SELECT pg_temp.step('the owner changes the administrator role', 'o', $q$UPDATE roles SET permissions = 2 WHERE id = {d}$q$, '1');
SELECT pg_temp.step('the owner changes a system role', 'o', $q$UPDATE roles SET permissions = 256 WHERE id = {y}$q$, '1');
SELECT pg_temp.step('the owner deletes a role with Ban Members', 'o', $q$DELETE FROM roles WHERE id = {b}$q$, '1');
SELECT pg_temp.step('the owner deletes a system role', 'o', $q$DELETE FROM roles WHERE id = {y}$q$, '0');
SELECT pg_temp.step('signed out: makes a role', 'anon', $q$INSERT INTO roles (server_id, name, permissions) VALUES ({s}, 'new ' || gen_random_uuid(), 0)$q$, '42501');
SELECT pg_temp.step('signed out: changes a role', 'anon', $q$UPDATE roles SET permissions = 0 WHERE id = {m}$q$, '0');
SELECT pg_temp.step('signed out: deletes a role', 'anon', $q$DELETE FROM roles WHERE id = {m}$q$, '0');

-- ── Giving and taking roles ───────────────────────────────────────────────────
SELECT pg_temp.cast_as('member r', 'member m');
SELECT pg_temp.step('Manage Roles gives themself Administrator', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({a}, {d})$q$, '42501');
SELECT pg_temp.step('Manage Roles gives themself Kick Members', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({a}, {k})$q$, '42501');
SELECT pg_temp.step('Manage Roles gives somebody else Administrator', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {d})$q$, '42501');
SELECT pg_temp.step('Manage Roles gives somebody Publish Boards', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {p})$q$, '42501');
SELECT pg_temp.step('Manage Roles gives a role of another space', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {nr})$q$, '42501');
SELECT pg_temp.holds('nobody became an administrator', $q$NOT private.user_has_permission({s}, {a}, 1::bigint) AND NOT private.user_has_permission({s}, {t}, 1::bigint)$q$);
SELECT pg_temp.step('Manage Roles gives a system role', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {y})$q$, '1');
SELECT pg_temp.step('Manage Roles gives their own role', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {r})$q$, '1');
SELECT pg_temp.step('Manage Roles takes a role', 'a', $q$DELETE FROM user_roles WHERE user_id = {t} AND role_id = {m}$q$, '1');
SELECT pg_temp.step('Manage Roles takes the role of the owner', 'a', $q$DELETE FROM user_roles WHERE user_id = {o} AND role_id = {d}$q$, '0');
SELECT pg_temp.step('Manage Roles takes their own role', 'a', $q$DELETE FROM user_roles WHERE user_id = {a} AND role_id = {r}$q$, '1');
SELECT pg_temp.step('and gives nothing after that', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({a}, {r})$q$, '42501');
SELECT pg_temp.cast_as('member r', 'member kb');
SELECT pg_temp.step('Manage Roles takes a role with more permissions', 'a', $q$DELETE FROM user_roles WHERE user_id = {t} AND role_id = {k}$q$, '0');
SELECT pg_temp.step('Manage Roles takes a role with Ban Members', 'a', $q$DELETE FROM user_roles WHERE user_id = {t} AND role_id = {b}$q$, '0');
SELECT pg_temp.cast_as('member r', 'member bm');
SELECT pg_temp.step('Manage Roles takes any role from somebody who may ban', 'a', $q$DELETE FROM user_roles WHERE user_id = {t} AND role_id = {m}$q$, '0');
SELECT pg_temp.cast_as('member rb', 'member b');
SELECT pg_temp.step('Manage Roles and Ban Members take Ban Members from somebody', 'a', $q$DELETE FROM user_roles WHERE user_id = {t} AND role_id = {b}$q$, '0');
SELECT pg_temp.step('Manage Roles and Ban Members give up Ban Members', 'a', $q$DELETE FROM user_roles WHERE user_id = {a} AND role_id = {b}$q$, '1');
SELECT pg_temp.cast_as('member d', 'member dk');
SELECT pg_temp.step('an administrator gives Administrator', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {y})$q$, '1');
SELECT pg_temp.step('an administrator takes a role from an administrator', 'a', $q$DELETE FROM user_roles WHERE user_id = {t} AND role_id = {k}$q$, '0');
SELECT pg_temp.step('an administrator takes the role of the owner', 'a', $q$DELETE FROM user_roles WHERE user_id = {o} AND role_id = {d}$q$, '0');
SELECT pg_temp.cast_as('member d', 'member');
SELECT pg_temp.step('an administrator makes somebody an administrator', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {d})$q$, '1');
SELECT pg_temp.step('and cannot undo it', 'a', $q$DELETE FROM user_roles WHERE user_id = {t} AND role_id = {d}$q$, '0');
SELECT pg_temp.step('the owner undoes it', 'o', $q$DELETE FROM user_roles WHERE user_id = {t} AND role_id = {d}$q$, '1');
SELECT pg_temp.step('the owner gives Publish Boards', 'o', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {p})$q$, '1');
SELECT pg_temp.step('the owner takes it back', 'o', $q$DELETE FROM user_roles WHERE user_id = {t} AND role_id = {p}$q$, '1');
SELECT pg_temp.cast_as('member k', 'member m');
SELECT pg_temp.step('Kick Members gives a role', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {y})$q$, '42501');
SELECT pg_temp.step('Kick Members takes a role', 'a', $q$DELETE FROM user_roles WHERE user_id = {t} AND role_id = {m}$q$, '0');
SELECT pg_temp.cast_as('moderator', 'member m');
SELECT pg_temp.step('a moderator gives a role', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {y})$q$, '42501');
SELECT pg_temp.step('a moderator takes a role', 'a', $q$DELETE FROM user_roles WHERE user_id = {t} AND role_id = {m}$q$, '0');
SELECT pg_temp.cast_as('admin', 'member m');
SELECT pg_temp.step('an admin without a role gives a role', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {y})$q$, '42501');
SELECT pg_temp.step('an admin without a role takes a role', 'a', $q$DELETE FROM user_roles WHERE user_id = {t} AND role_id = {m}$q$, '0');
SELECT pg_temp.step('signed out: gives a role', 'anon', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {y})$q$, '42501');
SELECT pg_temp.step('signed out: takes a role', 'anon', $q$DELETE FROM user_roles WHERE user_id = {t} AND role_id = {m}$q$, '0');

-- ── Kicking ───────────────────────────────────────────────────────────────────
SELECT pg_temp.cast_as('moderator', 'member');
SELECT pg_temp.step('a moderator kicks a member', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.cast_as('moderator m', 'member m');
SELECT pg_temp.step('a moderator with the Member role kicks a member with it', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.cast_as('moderator', 'moderator');
SELECT pg_temp.step('a moderator kicks a moderator', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('moderator', 'admin');
SELECT pg_temp.step('a moderator kicks an admin', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('moderator', 'member k');
SELECT pg_temp.step('a moderator kicks somebody with Kick Members', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('moderator', 'member b');
SELECT pg_temp.step('a moderator kicks somebody with Ban Members', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('moderator', 'member r');
SELECT pg_temp.step('a moderator kicks somebody with Manage Roles', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('moderator', 'member p');
SELECT pg_temp.step('a moderator kicks somebody with Publish Boards', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('moderator', 'member d');
SELECT pg_temp.step('a moderator kicks an administrator', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('member k', 'member');
SELECT pg_temp.step('Kick Members kicks a member', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.cast_as('member k', 'moderator');
SELECT pg_temp.step('Kick Members kicks a moderator', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('member k', 'member k');
SELECT pg_temp.step('Kick Members kicks somebody with Kick Members', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('member d', 'member');
SELECT pg_temp.step('an administrator kicks a member', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.cast_as('member m', 'member');
SELECT pg_temp.step('a member with the Member role kicks a member', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('member r', 'member');
SELECT pg_temp.step('Manage Roles kicks a member', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('admin', 'moderator');
SELECT pg_temp.step('an admin kicks a moderator', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.cast_as('admin', 'member p');
SELECT pg_temp.step('an admin kicks somebody with Publish Boards', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.cast_as(NULL, 'member');
SELECT pg_temp.step('somebody outside the space kicks a member', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.cast_as('moderator', 'member m');
SELECT pg_temp.step('a moderator kicks the owner', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {o}$q$, '0');
SELECT pg_temp.step('a moderator kicks in another space', 'a', $q$DELETE FROM members WHERE server_id = {n} AND user_id = {t}$q$, '0');
SELECT pg_temp.step('a moderator kicks everybody else: only the plain member goes', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id <> {a}$q$, '1');
SELECT pg_temp.holds('the roles went with the membership', $q$(SELECT count(*) = 0 FROM user_roles WHERE user_id = {t} AND role_id = {m})$q$);
SELECT pg_temp.step('a kicked member comes back', 't', $q$INSERT INTO members (server_id, user_id, role) VALUES ({s}, {t}, 'member')$q$, '1');
SELECT pg_temp.step('a moderator still cannot ban', 'a', $q$INSERT INTO bans (server_id, user_id, banned_by) VALUES ({s}, {t}, {a})$q$, '42501');
SELECT pg_temp.step('a moderator leaves', 'a', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {a}$q$, '1');
SELECT pg_temp.step('signed out: kicks a member', 'anon', $q$DELETE FROM members WHERE server_id = {s} AND user_id = {t}$q$, '0');

-- ── Changing a membership ─────────────────────────────────────────────────────
SELECT pg_temp.cast_as('admin', 'member');
SELECT pg_temp.step('an admin puts somebody else in the place of a member', 'a', $q$UPDATE members SET user_id = {o} WHERE server_id = {s} AND user_id = {t}$q$, '42501');
SELECT pg_temp.step('an admin writes whose membership it is', 'a', $q$UPDATE members SET user_id = user_id WHERE server_id = {s} AND user_id = {t}$q$, '42501');
SELECT pg_temp.step('an admin moves a membership to another space', 'a', $q$UPDATE members SET server_id = {n} WHERE server_id = {s} AND user_id = {t}$q$, '42501');
SELECT pg_temp.step('an admin changes the date of joining', 'a', $q$UPDATE members SET joined_at = now() WHERE server_id = {s} AND user_id = {t}$q$, '42501');
SELECT pg_temp.step('an admin makes a member an owner', 'a', $q$UPDATE members SET role = 'owner' WHERE server_id = {s} AND user_id = {t}$q$, '42501');
SELECT pg_temp.step('an admin sets a nickname', 'a', $q$UPDATE members SET nickname = 'x' WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.step('an admin makes a member an admin', 'a', $q$UPDATE members SET role = 'admin' WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.step('the owner makes an admin an owner', 'o', $q$UPDATE members SET role = 'owner' WHERE server_id = {s} AND user_id = {t}$q$, '1');
SELECT pg_temp.cast_as('moderator', 'member');
SELECT pg_temp.step('a moderator changes a role', 'a', $q$UPDATE members SET role = 'moderator' WHERE server_id = {s} AND user_id = {t}$q$, '0');
SELECT pg_temp.step('signed out: changes a membership', 'anon', $q$UPDATE members SET role = 'admin' WHERE server_id = {s} AND user_id = {t}$q$, '42501');

-- ── Grants ────────────────────────────────────────────────────────────────────
SELECT pg_temp.holds('the helpers are closed to signed-out visitors', $q$NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'private'::regnamespace AND p.proname IN ('held_permissions', 'can_grant', 'can_change_role', 'can_kick') AND has_function_privilege('anon', p.oid, 'EXECUTE')) AND (SELECT count(*) = 4 FROM pg_proc p WHERE p.pronamespace = 'private'::regnamespace AND p.proname IN ('held_permissions', 'can_grant', 'can_change_role', 'can_kick'))$q$);
SELECT pg_temp.holds('of a membership, only role and nickname can be changed', $q$(SELECT array_agg(attname::text ORDER BY attname) = ARRAY['nickname', 'role'] FROM pg_attribute WHERE attrelid = 'members'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('authenticated', attrelid, attnum, 'UPDATE'))$q$);
SELECT pg_temp.holds('nobody asks directly what somebody holds', $q$NOT has_function_privilege('authenticated', 'private.held_permissions(uuid, uuid)', 'EXECUTE')$q$);
\o

SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name || (CASE WHEN ok THEN '' ELSE ' -> ' || coalesce(got, 'null') END) FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END)
FROM pg_temp.results;
ROLLBACK;
