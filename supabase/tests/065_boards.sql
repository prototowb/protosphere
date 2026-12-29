-- Regression suite for migrations 065 and 067 (boards).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies both,
-- then works with boards as real `anon` / `authenticated` users (forged
-- request.jwt.claims). After every step the checks that belong to the end of a
-- transaction are run.
--
-- Local stack:
--
--   docker cp supabase/migrations/065_boards.sql supabase_db_protocode-chat:/tmp/065.sql
--   docker cp supabase/migrations/067_board_min_sources.sql supabase_db_protocode-chat:/tmp/067.sql
--   docker cp supabase/tests/065_boards.sql      supabase_db_protocode-chat:/tmp/t065.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t065.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where 065 is already applied,
-- drop its \i line; 067 is idempotent. Anywhere other than a local stack, run
-- it only as a rolled-back dry run.
--
-- Requires a database at 065 with at least three profiles.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

\i /tmp/065.sql
\i /tmp/067.sql

CREATE TABLE pg_temp.results (name text, ok boolean, got text);

-- ── Fixtures (as postgres, all rolled back) ────────────────────────────────
-- P: community owner; member of the home space H with a role that may publish.
-- M: member of H with a role that has Manage Messages.
-- X: member of H without any role there; owns space S and is administrator of
--    it.
SELECT NULL FROM set_config('t.p', coalesce((SELECT owner_id::text FROM community_settings), (SELECT id::text FROM profiles ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.m', coalesce((SELECT id::text FROM profiles WHERE id::text <> current_setting('t.p') ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.x', coalesce((SELECT id::text FROM profiles WHERE id::text NOT IN (current_setting('t.p'), current_setting('t.m')) ORDER BY created_at, id LIMIT 1), ''), true);
DO $$
BEGIN
  IF current_setting('t.p') = '' OR current_setting('t.m') = '' OR current_setting('t.x') = '' THEN
    RAISE EXCEPTION 'fixtures: need three profiles';
  END IF;
END $$;
SELECT NULL FROM set_config('t.h', '00000000-0000-0000-0000-00000226a001', true);
SELECT NULL FROM set_config('t.s', '00000000-0000-0000-0000-00000226a002', true);
INSERT INTO servers (id, name, owner_id) VALUES
  (current_setting('t.h')::uuid, 'fixture-065 home', current_setting('t.p')::uuid),
  (current_setting('t.s')::uuid, 'fixture-065 other', current_setting('t.x')::uuid);
INSERT INTO members (server_id, user_id, role) VALUES
  (current_setting('t.h')::uuid, current_setting('t.p')::uuid, 'owner'),
  (current_setting('t.h')::uuid, current_setting('t.m')::uuid, 'member'),
  (current_setting('t.h')::uuid, current_setting('t.x')::uuid, 'member'),
  (current_setting('t.s')::uuid, current_setting('t.x')::uuid, 'owner');
INSERT INTO roles (id, server_id, name, permissions) VALUES
  ('00000000-0000-0000-0000-00000226b001', current_setting('t.h')::uuid, 'Curator', 68719476736),
  ('00000000-0000-0000-0000-00000226b002', current_setting('t.h')::uuid, 'Mod', 1048576),
  ('00000000-0000-0000-0000-00000226b003', current_setting('t.s')::uuid, 'Owner', 1099511627776);
INSERT INTO user_roles (user_id, role_id) VALUES
  (current_setting('t.p')::uuid, '00000000-0000-0000-0000-00000226b001'),
  (current_setting('t.m')::uuid, '00000000-0000-0000-0000-00000226b002'),
  (current_setting('t.x')::uuid, '00000000-0000-0000-0000-00000226b003');
UPDATE community_settings SET owner_id = current_setting('t.p')::uuid, home_space_id = current_setting('t.h')::uuid, setup_complete = true;

-- step: run a statement as p, m, x or anon and compare the outcome: the number
-- of rows, or the SQLSTATE of the refusal. Accepted changes stay. In stmt,
-- {b} {c} {d} are the boards below, {h} {s} the spaces, {p} {m} {x} the users.
CREATE FUNCTION pg_temp.fill(stmt text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE k text;
BEGIN
  FOREACH k IN ARRAY ARRAY['h', 's', 'p', 'm', 'x', 'b', 'c', 'd'] LOOP
    stmt := replace(stmt, '{' || k || '}', quote_literal(coalesce(current_setting('t.' || k, true), '')));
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
    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;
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
CREATE FUNCTION pg_temp.board_of(who text, t text) RETURNS text LANGUAGE sql AS $$
  SELECT id::text FROM boards WHERE owner_id = current_setting('t.' || who)::uuid AND title = t $$;

-- Refused with 42501: permission. 23514: a rule of the data. P0002: no such
-- board for this user. 22023: wrong state or address.
SET client_min_messages = warning;
\o /dev/null

-- ── Private boards ──────────────────────────────────────────────────────────
SELECT pg_temp.step('creates a board', 'p', $q$INSERT INTO boards (space_id, title) VALUES ({h}, 'B-065')$q$, '1');
SELECT set_config('t.b', pg_temp.board_of('p', 'B-065'), true);
SELECT pg_temp.holds('a new board is private and belongs to its creator', $q$(SELECT status = 'private' AND owner_id = {p}::uuid AND slug IS NULL FROM boards WHERE id = {b})$q$);
SELECT pg_temp.step('creates one in a space without being a member', 'p', $q$INSERT INTO boards (space_id, title) VALUES ({s}, 'no')$q$, '42501');
SELECT pg_temp.step('creates one for somebody else', 'x', $q$INSERT INTO boards (space_id, title, owner_id) VALUES ({h}, 'no', {p})$q$, '42501');
SELECT pg_temp.step('creates one as published', 'p', $q$INSERT INTO boards (space_id, title, status) VALUES ({h}, 'no', 'published')$q$, '42501');
SELECT pg_temp.step('creates a board', 'anon', $q$INSERT INTO boards (space_id, title) VALUES ({h}, 'no')$q$, '42501');
SELECT pg_temp.step('reads the private board', 'p', $q$SELECT 1 FROM boards WHERE id = {b}$q$, '1');
SELECT pg_temp.step('reads somebody''s private board', 'x', $q$SELECT 1 FROM boards WHERE id = {b}$q$, '0');
SELECT pg_temp.step('reads a private board', 'm', $q$SELECT 1 FROM boards WHERE id = {b}$q$, '0');
SELECT pg_temp.step('reads a private board', 'anon', $q$SELECT 1 FROM boards WHERE id = {b}$q$, '0');
SELECT pg_temp.step('adds two items, one without a note', 'p', $q$INSERT INTO board_items (board_id, url, title, note, section, position) VALUES
  ({b}, 'https://learn.example.org/lesson/1/2/3?course=python', 'one', 'why', 'Start', 1),
  ({b}, 'https://example.org/a(b)#c', 'two', ' ', NULL, 2)$q$, '2');
SELECT pg_temp.step('adds an item to somebody''s board', 'x', $q$INSERT INTO board_items (board_id, url, title) VALUES ({b}, 'https://example.org', 'no')$q$, '42501');
SELECT pg_temp.step('reads items of a private board', 'x', $q$SELECT 1 FROM board_items WHERE board_id = {b}$q$, '0');
SELECT pg_temp.step('reads items of a private board', 'anon', $q$SELECT 1 FROM board_items WHERE board_id = {b}$q$, '0');
SELECT pg_temp.step('changes somebody''s items', 'x', $q$UPDATE board_items SET title = 'no' WHERE board_id = {b}$q$, '0');
SELECT pg_temp.step('deletes somebody''s items', 'x', $q$DELETE FROM board_items WHERE board_id = {b}$q$, '0');
SELECT pg_temp.step('deletes somebody''s board', 'x', $q$DELETE FROM boards WHERE id = {b}$q$, '0');

-- ── Links and texts ─────────────────────────────────────────────────────────
SELECT pg_temp.step('adds the link ' || left(replace(u, E'\n', '\n'), 60), 'p', format($q$INSERT INTO board_items (board_id, url, title) VALUES ({b}, %L, 'no')$q$, u), '23514')
FROM unnest(ARRAY['http://example.org', 'javascript:alert(1)', 'data:text/html,x', '//example.org', 'https://', 'https:///x', 'https://user@example.org',
  'https://chat.example.org@evil.example', 'https://example.org/a b', 'https://example.org/"x', 'https://example.org/<x', E'https://example.org/\nx',
  E'https://example.org\\@evil.example', ' https://example.org', 'HTTPS://example.org', 'https://example.org/' || repeat('x', 2048)]) u;
SELECT pg_temp.step('adds an item without a title', 'p', $q$INSERT INTO board_items (board_id, url, title) VALUES ({b}, 'https://example.org', ' ')$q$, '23514');
SELECT pg_temp.step('creates a board without a title', 'p', $q$INSERT INTO boards (space_id, title) VALUES ({h}, '  ')$q$, '23514');
SELECT pg_temp.step('writes an introduction that is too long', 'p', $q$UPDATE boards SET intro = repeat('x', 4001) WHERE id = {b}$q$, '23514');
SELECT pg_temp.step('adds more than 200 items', 'p', $q$INSERT INTO board_items (board_id, url, title) SELECT {b}, 'https://example.org', 'n' FROM generate_series(1, 199)$q$, '23514');

-- ── Publishing ──────────────────────────────────────────────────────────────
SELECT pg_temp.step('writes ' || c, 'p', format('UPDATE boards SET %s WHERE id = {b}', c), '42501')
FROM unnest(ARRAY['status = ''published''', 'slug = ''abc''', 'owner_id = {x}', 'space_id = {s}', 'copied_from = NULL', 'published_at = now()']) c;
SELECT pg_temp.step('publishes with a note missing', 'p', $q$SELECT publish_board({b}, 'board-065')$q$, '23514');
SELECT pg_temp.step('adds the missing note', 'p', $q$UPDATE board_items SET note = 'why' WHERE board_id = {b} AND title = 'two'$q$, '1');
SELECT pg_temp.step('publishes without an introduction', 'p', $q$SELECT publish_board({b}, 'board-065')$q$, '23514');
SELECT pg_temp.step('writes the introduction', 'p', $q$UPDATE boards SET intro = 'hello' WHERE id = {b}$q$, '1');
SELECT pg_temp.step('creates a second board', 'p', $q$INSERT INTO boards (space_id, title, intro) VALUES ({h}, 'F-065', 'hello')$q$, '1');
SELECT pg_temp.step('gives it one item', 'p', $q$INSERT INTO board_items (board_id, url, title, note) SELECT id, 'https://example.org', 'n', 'why' FROM boards WHERE title = 'F-065'$q$, '1');
SELECT pg_temp.step('publishes it with one item', 'p', $q$SELECT publish_board((SELECT id FROM boards WHERE title = 'F-065'), 'f-065')$q$, '23514');
SELECT pg_temp.step('publishes without an address', 'p', $q$SELECT publish_board({b})$q$, '22023');
SELECT pg_temp.step('publishes with a malformed address', 'p', $q$SELECT publish_board({b}, 'Board 065')$q$, '23514');
SELECT pg_temp.step('publishes with a reserved address', 'p', $q$SELECT publish_board({b}, 'new')$q$, '23514');
SELECT pg_temp.step('publishes somebody''s board', 'x', $q$SELECT publish_board({b}, 'board-065')$q$, 'P0002');
SELECT pg_temp.step('publishes a board', 'anon', $q$SELECT publish_board({b}, 'board-065')$q$, '42501');
SELECT pg_temp.step('publishes the board', 'p', $q$SELECT publish_board({b}, 'board-065')$q$, '1');
SELECT pg_temp.step('publishes it again', 'p', $q$SELECT publish_board({b}, 'board-065')$q$, '22023');
SELECT pg_temp.step('reads the published board by its address', 'anon', $q$SELECT 1 FROM boards WHERE slug = 'board-065'$q$, '1');
SELECT pg_temp.step('reads its items', 'anon', $q$SELECT 1 FROM board_items WHERE board_id = {b}$q$, '2');
SELECT pg_temp.step('changes a published board', 'anon', $q$UPDATE boards SET title = 'no' WHERE id = {b}$q$, '42501');
SELECT pg_temp.step('deletes items of a published board', 'anon', $q$DELETE FROM board_items WHERE board_id = {b}$q$, '42501');

-- X: complete boards, but no permission that counts.
SELECT pg_temp.step('creates a board in the home space', 'x', $q$INSERT INTO boards (space_id, title, intro) VALUES ({h}, 'C-065', 'hello')$q$, '1');
SELECT pg_temp.step('creates a board in their own space', 'x', $q$INSERT INTO boards (space_id, title, intro) VALUES ({s}, 'D-065', 'hello')$q$, '1');
SELECT set_config('t.c', pg_temp.board_of('x', 'C-065'), true), set_config('t.d', pg_temp.board_of('x', 'D-065'), true);
SELECT pg_temp.step('adds items to both', 'x', $q$INSERT INTO board_items (board_id, url, title, note)
  SELECT b::uuid, 'https://example.org', 'n', 'why' FROM unnest(ARRAY[{c}, {d}]) b, generate_series(1, 2)$q$, '4');
SELECT pg_temp.step('publishes in the home space without the permission', 'x', $q$SELECT publish_board({c}, 'c-065')$q$, '42501');
SELECT pg_temp.step('publishes in their own space as its administrator', 'x', $q$SELECT publish_board({d}, 'd-065')$q$, '42501');
SELECT pg_temp.step('makes their own space the home space', 'x', $q$UPDATE community_settings SET home_space_id = {s}$q$, '0');
UPDATE community_settings SET setup_complete = false;
SELECT pg_temp.step('makes it the home space during setup', 'x', $q$UPDATE community_settings SET home_space_id = {s}$q$, '42501');
UPDATE community_settings SET setup_complete = true;
SELECT pg_temp.step('hands their own space to the community owner', 'x', $q$UPDATE servers SET owner_id = {p} WHERE id = {s}$q$, '1');
SELECT pg_temp.step('and publishes there', 'x', $q$SELECT publish_board({d}, 'd-065')$q$, '42501');

-- ── After publishing ────────────────────────────────────────────────────────
SELECT pg_temp.step('removes a needed item', 'p', $q$DELETE FROM board_items WHERE board_id = {b} AND title = 'one'$q$, '23514');
SELECT pg_temp.step('empties a note', 'p', $q$UPDATE board_items SET note = '' WHERE board_id = {b} AND title = 'one'$q$, '23514');
SELECT pg_temp.step('moves a needed item to another board', 'p', $q$WITH o AS (INSERT INTO boards (space_id, title) VALUES ({h}, 'E-065') RETURNING id)
  SELECT 1 FROM o$q$, '1');
SELECT pg_temp.step('(the move)', 'p', $q$UPDATE board_items SET board_id = (SELECT id FROM boards WHERE title = 'E-065') WHERE board_id = {b} AND title = 'one'$q$, '23514');
SELECT pg_temp.step('empties the introduction', 'p', $q$UPDATE boards SET intro = ' ' WHERE id = {b}$q$, '23514');
SELECT pg_temp.step('replaces an item in one transaction', 'p', $q$WITH d AS (DELETE FROM board_items WHERE board_id = {b} AND title = 'one')
  INSERT INTO board_items (board_id, url, title, note, position) VALUES ({b}, 'https://example.org/new', 'four', 'why', 1)$q$, '1');
SELECT pg_temp.step('replaces an item with two statements in one transaction', 'p', $q$DO $d$ BEGIN
  DELETE FROM board_items WHERE board_id = {b} AND title = 'two';
  INSERT INTO board_items (board_id, url, title, note, position) VALUES ({b}, 'https://example.org/new2', 'two', 'why', 2);
END $d$$q$, '0');
SELECT pg_temp.step('changes the title', 'p', $q$UPDATE boards SET title = 'B-065 new' WHERE id = {b}$q$, '1');

-- ── Hiding ──────────────────────────────────────────────────────────────────
SELECT pg_temp.step('hides a board without the permission', 'x', $q$SELECT hide_board({b})$q$, 'P0002');
SELECT pg_temp.step('hides a board', 'anon', $q$SELECT hide_board({b})$q$, '42501');
SELECT pg_temp.step('hides the board', 'm', $q$SELECT hide_board({b})$q$, '1');
SELECT pg_temp.step('reads the hidden board', 'anon', $q$SELECT 1 FROM boards WHERE id = {b}$q$, '0');
SELECT pg_temp.step('reads items of the hidden board', 'anon', $q$SELECT 1 FROM board_items WHERE board_id = {b}$q$, '0');
SELECT pg_temp.step('reads the hidden board', 'x', $q$SELECT 1 FROM boards WHERE id = {b}$q$, '0');
SELECT pg_temp.step('reads the hidden board', 'm', $q$SELECT 1 FROM boards WHERE id = {b}$q$, '1');
SELECT pg_temp.step('reads their hidden board', 'p', $q$SELECT 1 FROM boards WHERE id = {b}$q$, '1');
SELECT pg_temp.step('publishes the hidden board again', 'p', $q$SELECT publish_board({b}, 'board-065')$q$, '22023');
SELECT pg_temp.step('takes the hidden board back to private', 'p', $q$SELECT unpublish_board({b})$q$, 'P0002');
SELECT pg_temp.step('restores their hidden board', 'p', $q$SELECT restore_board({b})$q$, 'P0002');
SELECT pg_temp.step('copies a hidden board', 'x', $q$SELECT copy_board({b})$q$, 'P0002');
SELECT pg_temp.step('removes items while hidden', 'p', $q$DELETE FROM board_items WHERE board_id = {b} AND title = 'four'$q$, '1');
SELECT pg_temp.step('restores an incomplete board', 'm', $q$SELECT restore_board({b})$q$, '23514');
SELECT pg_temp.step('adds an item while hidden', 'p', $q$INSERT INTO board_items (board_id, url, title, note) VALUES ({b}, 'https://example.org/5', 'five', 'why')$q$, '1');
SELECT pg_temp.step('restores the board', 'm', $q$SELECT restore_board({b})$q$, '1');
SELECT pg_temp.holds('hiding and restoring are in the audit log', $q$(SELECT array_agg(action ORDER BY action) = ARRAY['board.hide', 'board.restore']
  FROM audit_log WHERE target_type = 'board' AND target_id = {b} AND actor_id = {m}::uuid AND server_id = {h}::uuid)$q$);

-- ── Discussing ──────────────────────────────────────────────────────────────
SELECT pg_temp.step('writes the discussion directly', 'p', $q$UPDATE boards SET discussion_id = NULL WHERE id = {b}$q$, '42501');
SELECT pg_temp.step('opens the discussion', 'anon', $q$SELECT discuss_board({b})$q$, '42501');
SELECT pg_temp.step('opens the discussion of a private board', 'p', $q$SELECT discuss_board({c})$q$, 'P0002');
SELECT pg_temp.step('opens the discussion', 'x', $q$SELECT discuss_board({b}, 'about it')$q$, '1');
SELECT set_config('t.t1', (SELECT discussion_id::text FROM boards WHERE slug = 'board-065'), true);
SELECT pg_temp.holds('it is a thread by the first member who asked', $q$(SELECT type = 'thread' AND created_by = {x}::uuid AND space_id = {h}::uuid AND title = 'B-065 new' AND body = 'about it'
  FROM forum_posts WHERE id = current_setting('t.t1')::uuid)$q$);
SELECT pg_temp.step('opens the same discussion', 'm', $q$SELECT 1 FROM discuss_board({b}, 'other') d WHERE d::text = current_setting('t.t1')$q$, '1');
UPDATE forum_posts SET is_deleted = true WHERE id = current_setting('t.t1')::uuid;
SELECT pg_temp.step('opens a new one after it was deleted', 'm', $q$SELECT 1 FROM discuss_board({b}) d WHERE d::text <> current_setting('t.t1')$q$, '1');

-- ── Copying and reporting ───────────────────────────────────────────────────
DELETE FROM members WHERE server_id = current_setting('t.h')::uuid AND user_id = current_setting('t.x')::uuid;
SELECT pg_temp.step('copies a published board', 'anon', $q$SELECT copy_board({b})$q$, '42501');
SELECT pg_temp.step('copies a private board', 'p', $q$SELECT copy_board({c})$q$, 'P0002');
SELECT pg_temp.step('copies a published board without being a member', 'x', $q$SELECT copy_board({b})$q$, '1');
SELECT pg_temp.holds('the copy is private, complete and names its original', $q$(SELECT c.status = 'private' AND c.slug IS NULL AND c.copied_from = {b}::uuid AND c.copied_from_title = 'B-065 new'
  AND (SELECT count(*) = 2 FROM board_items WHERE board_id = c.id) FROM boards c WHERE owner_id = {x}::uuid AND copied_from IS NOT NULL)$q$);
SELECT pg_temp.holds('the copy has no discussion yet', $q$(SELECT discussion_id IS NULL FROM boards WHERE owner_id = {x}::uuid AND copied_from IS NOT NULL)$q$);
SELECT pg_temp.step('opens the discussion without being a member', 'x', $q$SELECT discuss_board({b})$q$, '42501');
SELECT pg_temp.step('reports a board', 'x', $q$INSERT INTO reports (reporter_id, reported_type, reported_id, server_id, category) VALUES ({x}, 'board', {b}, {h}, 'spam')$q$, '1');
SELECT pg_temp.step('reads the report', 'm', $q$SELECT 1 FROM reports WHERE reported_type = 'board' AND reported_id = {b}$q$, '1');

-- ── Losing the permission ───────────────────────────────────────────────────
DELETE FROM members WHERE server_id = current_setting('t.h')::uuid AND user_id = current_setting('t.p')::uuid;
SELECT pg_temp.step('changes a published board after leaving the space', 'p', $q$UPDATE boards SET title = 'no' WHERE id = {b}$q$, '0');
SELECT pg_temp.step('changes its items', 'p', $q$UPDATE board_items SET title = 'no' WHERE board_id = {b}$q$, '0');
SELECT pg_temp.step('takes it back to private', 'p', $q$SELECT unpublish_board({b})$q$, '1');
SELECT pg_temp.step('publishes it again', 'p', $q$SELECT publish_board({b})$q$, '42501');
INSERT INTO members (server_id, user_id, role) VALUES (current_setting('t.h')::uuid, current_setting('t.p')::uuid, 'member');
-- Since 068 the role ends with the membership; give it again.
INSERT INTO user_roles (user_id, role_id) VALUES (current_setting('t.p')::uuid, '00000000-0000-0000-0000-00000226b001') ON CONFLICT DO NOTHING;
SELECT pg_temp.step('publishes it under another address', 'p', $q$SELECT publish_board({b}, 'other-065')$q$, '22023');
SELECT pg_temp.step('publishes it again as a member, at the old address', 'p', $q$SELECT publish_board({b})$q$, '1');
SELECT pg_temp.holds('address kept', $q$(SELECT slug = 'board-065' FROM boards WHERE id = {b})$q$);

-- ── Deleting ────────────────────────────────────────────────────────────────
SELECT pg_temp.step('deletes a published board', 'p', $q$DELETE FROM boards WHERE id = {b}$q$, '1');
SELECT pg_temp.holds('its items are gone, the copy stays and keeps the credit', $q$NOT EXISTS (SELECT 1 FROM board_items WHERE board_id = {b})
  AND (SELECT count(*) = 1 FROM boards WHERE copied_from IS NULL AND copied_from_title = 'B-065 new')$q$);
SELECT pg_temp.step('chooses another home space', 'p', $q$UPDATE community_settings SET home_space_id = {s}$q$, '1');
SELECT pg_temp.step('clears it', 'p', $q$UPDATE community_settings SET home_space_id = NULL$q$, '1');
SELECT pg_temp.holds('no home space: nobody can publish', $q$NOT private.can_publish_boards({h}, {p})$q$);
UPDATE community_settings SET home_space_id = current_setting('t.h')::uuid;
DELETE FROM servers WHERE id = current_setting('t.h')::uuid;
SELECT pg_temp.holds('deleting the home space clears the setting and its boards', $q$(SELECT home_space_id IS NULL FROM community_settings) AND NOT EXISTS (SELECT 1 FROM boards WHERE space_id = {h})$q$);

-- ── Functions ───────────────────────────────────────────────────────────────
INSERT INTO pg_temp.results
SELECT format('%s.%s: grants [%s], search_path pinned', n.nspname, p.proname, v.want),
  p.proconfig = ARRAY['search_path=public, pg_temp']
  AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
  AND has_function_privilege('authenticated', p.oid, 'EXECUTE') = (v.want = 'authenticated'), p.proacl::text
FROM (VALUES ('publish_board', 'authenticated'), ('unpublish_board', 'authenticated'), ('hide_board', 'authenticated'), ('restore_board', 'authenticated'),
  ('copy_board', 'authenticated'), ('discuss_board', 'authenticated'), ('can_publish_boards', 'authenticated'), ('can_moderate_boards', 'authenticated'), ('require_publishable_board', 'none'),
  ('check_board_after_item_change', 'none'), ('set_board_updated_at', 'none')) AS v(f, want)
JOIN pg_proc p ON p.proname = v.f JOIN pg_namespace n ON n.oid = p.pronamespace;

\o
SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name || (CASE WHEN ok THEN '' ELSE ' got ' || coalesce(got, 'null') END) FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END)
FROM pg_temp.results;
ROLLBACK;
