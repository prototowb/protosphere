-- Regression suite for migration 074 (muting, categories, roles for new
-- members, lifting bans, names of new accounts).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 074,
-- then acts as real `anon` / `authenticated` users (forged request.jwt.claims).
--
-- Local stack:
--
--   docker cp supabase/migrations/074_muting_categories_default_roles_sign_up.sql supabase_db_protocode-chat:/tmp/074.sql
--   docker cp supabase/tests/074_muting_categories_default_roles_sign_up.sql      supabase_db_protocode-chat:/tmp/t074.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t074.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where it is already applied,
-- drop the \i line. Anywhere other than a local stack, run it only as a
-- rolled-back dry run.
--
-- Requires a database at 073 with at least three profiles.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

\i /tmp/074.sql

CREATE TABLE pg_temp.results (name text, ok boolean, got text);

-- ── Fixtures (as postgres, all rolled back) ────────────────────────────────
-- O owns the private spaces S and X. A acts, T is who it happens to.
-- cast_as() gives A and T a new standing before each group.
SELECT NULL FROM set_config('t.o', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.a', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id OFFSET 1 LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.t', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id OFFSET 2 LIMIT 1), ''), true);
DO $$
BEGIN
  IF current_setting('t.o') = '' OR current_setting('t.a') = '' OR current_setting('t.t') = '' THEN
    RAISE EXCEPTION 'fixtures: need three profiles';
  END IF;
END $$;
SELECT NULL FROM (VALUES ('s', 'a001'), ('x', 'a002'), ('w', 'a003'), ('c', 'a011'), ('xc', 'a012'), ('cat', 'a021'), ('cat2', 'a022'),
  ('g', 'b001'), ('u', 'b002'), ('k', 'b003'), ('m', 'b004'), ('b', 'b005'), ('n', 'b006'), ('d', 'b007'), ('e', 'b008'), ('f', 'b009'), ('r', 'b00a'),
  ('tm', 'c001'), ('xm', 'c002'), ('fp', 'c003'), ('fo', 'c004'), ('fc', 'c005'), ('bd', 'c006'), ('tp', 'd001'),
  ('u1', 'e001'), ('u2', 'e002'), ('u3', 'e003'), ('u4', 'e004'), ('u5', 'e005'), ('u6', 'e006'), ('u7', 'e007'), ('u8', 'e008'), ('u9', 'e009'), ('ua', 'e00a')) AS v(k, n),
  LATERAL set_config('t.' || v.k, '00000000-0000-0000-0000-00000237' || v.n, true);
INSERT INTO servers (id, name, description, owner_id, visibility) VALUES
  (current_setting('t.s')::uuid, 'fixture-074', 'd', current_setting('t.o')::uuid, 'private'),
  (current_setting('t.x')::uuid, 'fixture-074 other', 'd', current_setting('t.o')::uuid, 'private'),
  (current_setting('t.w')::uuid, 'fixture-074 open', 'd', current_setting('t.o')::uuid, 'public');
INSERT INTO members (server_id, user_id, role) VALUES (current_setting('t.x')::uuid, current_setting('t.o')::uuid, 'owner');
INSERT INTO channels (id, server_id, name, type, position) VALUES (current_setting('t.xc')::uuid, current_setting('t.x')::uuid, 'other', 'text', 0);
INSERT INTO roles (id, server_id, name, permissions) VALUES
  (current_setting('t.u')::uuid, current_setting('t.s')::uuid, 'role u', 67108864),
  (current_setting('t.g')::uuid, current_setting('t.s')::uuid, 'role g', 1024),
  (current_setting('t.k')::uuid, current_setting('t.s')::uuid, 'role k', 1),
  (current_setting('t.m')::uuid, current_setting('t.s')::uuid, 'role m', 512),
  (current_setting('t.b')::uuid, current_setting('t.s')::uuid, 'role b', 33554432),
  (current_setting('t.n')::uuid, current_setting('t.s')::uuid, 'role n', 134217728),
  (current_setting('t.d')::uuid, current_setting('t.s')::uuid, 'role d', 1099511627776);

-- cast_as: everything starts over. A gets a base role and maybe a letter for a
-- role of the space, T too. NULL leaves them outside.
--   u "Mute Members"  g "Manage Categories"  k "Manage Space"  m "Manage Channels"
--   b "Ban Members"   n "Manage Bans"        d "Administrator"
CREATE FUNCTION pg_temp.cast_as(a text, t text DEFAULT 'member') RETURNS void LANGUAGE plpgsql AS $$
DECLARE s uuid := current_setting('t.s')::uuid; o uuid := current_setting('t.o')::uuid; c uuid := current_setting('t.c')::uuid;
  tid uuid := current_setting('t.t')::uuid; aid uuid := current_setting('t.a')::uuid; v record;
BEGIN
  DELETE FROM channels WHERE server_id = s;
  DELETE FROM channel_categories WHERE server_id = s;
  DELETE FROM forum_posts WHERE space_id = s;
  DELETE FROM boards WHERE space_id = s;
  DELETE FROM mutes WHERE server_id = s;
  DELETE FROM bans WHERE server_id = s;
  DELETE FROM members WHERE server_id = s;
  INSERT INTO members (server_id, user_id, role) VALUES (s, o, 'owner');
  FOR v IN SELECT * FROM (VALUES (aid, a), (tid, t)) x(id, standing) WHERE standing IS NOT NULL LOOP
    INSERT INTO members (server_id, user_id, role) VALUES (s, v.id, split_part(v.standing, ' ', 1));
    IF split_part(v.standing, ' ', 2) <> '' THEN
      INSERT INTO user_roles (user_id, role_id) VALUES (v.id, current_setting('t.' || split_part(v.standing, ' ', 2))::uuid);
    END IF;
  END LOOP;
  INSERT INTO channel_categories (id, server_id, name) VALUES (current_setting('t.cat')::uuid, s, 'CAT');
  INSERT INTO channels (id, server_id, name, type, position, category_id) VALUES (c, s, 'one', 'text', 0, current_setting('t.cat')::uuid);
  INSERT INTO messages (id, channel_id, author_id, content) VALUES (current_setting('t.tm')::uuid, c, tid, 'by T');
  INSERT INTO forum_posts (id, space_id, type, title, created_by) VALUES
    (current_setting('t.fp')::uuid, s, 'thread', 'by T', tid), (current_setting('t.fo')::uuid, s, 'thread', 'by O', o);
  INSERT INTO forum_comments (id, post_id, author_id, content) VALUES (current_setting('t.fc')::uuid, current_setting('t.fo')::uuid, tid, 'by T');
  INSERT INTO polls (id, channel_id, question, created_by) VALUES (current_setting('t.tp')::uuid, c, 'tp', tid);
  INSERT INTO boards (id, space_id, owner_id, title, intro) VALUES (current_setting('t.bd')::uuid, s, o, 'board', 'intro');
  INSERT INTO board_items (board_id, url, title, note, position) SELECT current_setting('t.bd')::uuid, 'https://example.org/' || n, 'x', 'why', n FROM generate_series(0, 1) n;
  UPDATE boards SET status = 'published', slug = 'fixture-074', published_at = now() WHERE id = current_setting('t.bd')::uuid;
END $$;
-- muted: a mute as postgres. by_whom is a letter, until an interval from now.
CREATE FUNCTION pg_temp.muted(who text, until interval DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO mutes (server_id, user_id, muted_by, reason, expires_at)
  VALUES (current_setting('t.s')::uuid, current_setting('t.' || who)::uuid, current_setting('t.o')::uuid, 'why', now() + until);
$$;

-- step: run a statement as o, a, t or anon and compare the outcome: the number
-- of rows, or the SQLSTATE of the refusal. Accepted changes stay until the next
-- cast_as. In stmt, {x} is the id of x.
CREATE FUNCTION pg_temp.fill(stmt text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE k text;
BEGIN
  FOREACH k IN ARRAY ARRAY['s', 'x', 'w', 'c', 'xc', 'cat', 'cat2', 'g', 'u', 'k', 'm', 'b', 'n', 'd', 'e', 'f', 'r', 'tm', 'xm', 'fp', 'fo', 'fc', 'bd', 'tp',
    'u1', 'u2', 'u3', 'u4', 'u5', 'u6', 'u7', 'u8', 'u9', 'ua', 'o', 'a', 't'] LOOP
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
-- mutes_them, lifts_it: A mutes T, or lifts the mute O gave them.
CREATE FUNCTION pg_temp.mutes_them(a text, t text, want text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_temp.cast_as(a, t);
  PERFORM pg_temp.step(format('%s mutes %s', coalesce(a, 'an outsider'), coalesce(t, 'an outsider')), 'a', 'INSERT INTO mutes (server_id, user_id, muted_by) VALUES ({s}, {t}, {a})', want);
END $$;
CREATE FUNCTION pg_temp.lifts_it(a text, t text, want text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_temp.cast_as(a, t); PERFORM pg_temp.muted('t');
  PERFORM pg_temp.step(format('%s unmutes %s', coalesce(a, 'an outsider'), coalesce(t, 'somebody who left')), 'a', 'DELETE FROM mutes WHERE server_id = {s} AND user_id = {t}', want);
END $$;
\o /dev/null

-- ── Who mutes whom ──────────────────────────────────────────────────────────
SELECT pg_temp.mutes_them('moderator', 'member', '1');
SELECT pg_temp.mutes_them('moderator', 'moderator', '42501');
SELECT pg_temp.mutes_them('moderator', 'admin', '42501');
SELECT pg_temp.mutes_them('moderator', 'member u', '42501');
SELECT pg_temp.mutes_them('moderator', 'member b', '42501');
SELECT pg_temp.mutes_them('moderator', NULL, '42501');
SELECT pg_temp.mutes_them('admin', 'member', '1');
SELECT pg_temp.mutes_them('admin', 'member u', '1');
SELECT pg_temp.mutes_them('admin', 'moderator', '1');
SELECT pg_temp.mutes_them('admin', 'admin', '42501');
SELECT pg_temp.mutes_them('member u', 'member', '1');
SELECT pg_temp.mutes_them('member u', 'moderator', '42501');
SELECT pg_temp.mutes_them('member d', 'member', '1');
SELECT pg_temp.mutes_them('member d', 'moderator', '42501');
SELECT pg_temp.mutes_them('member', 'member', '42501');
SELECT pg_temp.mutes_them('member b', 'member', '42501');
SELECT pg_temp.mutes_them(NULL, 'member', '42501');
SELECT pg_temp.cast_as('moderator');
SELECT pg_temp.step('a moderator mutes the owner', 'a', 'INSERT INTO mutes (server_id, user_id, muted_by) VALUES ({s}, {o}, {a})', '42501');
SELECT pg_temp.step('a moderator mutes themselves', 'a', 'INSERT INTO mutes (server_id, user_id, muted_by) VALUES ({s}, {a}, {a})', '42501');
SELECT pg_temp.step('a mute in the name of somebody else', 'a', 'INSERT INTO mutes (server_id, user_id, muted_by) VALUES ({s}, {t}, {o})', '42501');
SELECT pg_temp.step('a mute in another space', 'a', 'INSERT INTO mutes (server_id, user_id, muted_by) VALUES ({x}, {t}, {a})', '42501');
SELECT pg_temp.step('signed out', 'anon', 'INSERT INTO mutes (server_id, user_id, muted_by) VALUES ({s}, {t}, {a})', '42501');
SELECT pg_temp.step('the owner mutes a moderator', 'o', 'INSERT INTO mutes (server_id, user_id, muted_by) VALUES ({s}, {a}, {o})', '1');
-- The app writes a mute like this, also over one that is there.
SELECT pg_temp.step('the way the app does it, twice: once', 'a', $q$INSERT INTO mutes (server_id, user_id, muted_by, reason, expires_at) VALUES ({s}, {t}, {a}, 'one', now() - interval '1 hour') ON CONFLICT (server_id, user_id) DO UPDATE SET server_id = excluded.server_id, user_id = excluded.user_id, muted_by = excluded.muted_by, reason = excluded.reason, expires_at = excluded.expires_at RETURNING *$q$, '1');
SELECT pg_temp.step('and again', 'a', $q$INSERT INTO mutes (server_id, user_id, muted_by, reason, expires_at) VALUES ({s}, {t}, {a}, 'two', NULL) ON CONFLICT (server_id, user_id) DO UPDATE SET server_id = excluded.server_id, user_id = excluded.user_id, muted_by = excluded.muted_by, reason = excluded.reason, expires_at = excluded.expires_at RETURNING *$q$, '1');
SELECT pg_temp.holds('the second one counts', $q$(SELECT reason = 'two' AND expires_at IS NULL FROM mutes WHERE server_id = {s} AND user_id = {t})$q$);
SELECT pg_temp.step('a mute is moved to the owner', 'a', 'UPDATE mutes SET user_id = {o} WHERE server_id = {s} AND user_id = {t}', '42501');
SELECT pg_temp.step('a mute is moved to another space', 'a', 'UPDATE mutes SET server_id = {x} WHERE server_id = {s} AND user_id = {t}', '42501');

-- ── Lifting a mute ──────────────────────────────────────────────────────────
SELECT pg_temp.lifts_it('moderator', 'member', '1');
SELECT pg_temp.lifts_it('moderator', 'moderator', '0');
SELECT pg_temp.lifts_it('moderator', NULL, '1');
SELECT pg_temp.lifts_it('admin', 'moderator', '1');
SELECT pg_temp.lifts_it('member u', 'member', '1');
SELECT pg_temp.lifts_it('member', 'member', '0');
SELECT pg_temp.lifts_it(NULL, 'member', '0');
SELECT pg_temp.cast_as('member', 'moderator'); SELECT pg_temp.muted('t');
SELECT pg_temp.step('a muted moderator lifts their own mute', 't', 'DELETE FROM mutes WHERE server_id = {s} AND user_id = {t}', '0');
SELECT pg_temp.step('or lets it run out', 't', 'UPDATE mutes SET expires_at = now() WHERE server_id = {s} AND user_id = {t}', '0');

-- ── Who sees mutes ──────────────────────────────────────────────────────────
SELECT pg_temp.step('the muted person sees their mute', 't', 'SELECT * FROM mutes WHERE server_id = {s}', '1');
SELECT pg_temp.step('another member doesn''t', 'a', 'SELECT * FROM mutes WHERE server_id = {s}', '0');
SELECT pg_temp.step('signed out nobody does', 'anon', 'SELECT * FROM mutes WHERE server_id = {s}', '0');
SELECT pg_temp.cast_as('moderator'); SELECT pg_temp.muted('t');
SELECT pg_temp.step('a moderator does', 'a', 'SELECT * FROM mutes WHERE server_id = {s}', '1');
SELECT pg_temp.cast_as('member u'); SELECT pg_temp.muted('t');
SELECT pg_temp.step('Mute Members does', 'a', 'SELECT * FROM mutes WHERE server_id = {s}', '1');

-- ── What a muted person can't do ────────────────────────────────────────────
CREATE FUNCTION pg_temp.writes(state text, want text, want_update text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_temp.step(state || ': writes a message', 't', $q$INSERT INTO messages (channel_id, author_id, content) VALUES ({c}, {t}, 'new') RETURNING *$q$, want);
  PERFORM pg_temp.step(state || ': changes a message', 't', $q$UPDATE messages SET content = 'changed', edited_at = now() WHERE id = {tm} RETURNING *$q$, want_update);
  PERFORM pg_temp.step(state || ': writes a forum post', 't', $q$INSERT INTO forum_posts (space_id, type, title, created_by) VALUES ({s}, 'thread', 'new', {t}) RETURNING *$q$, want);
  PERFORM pg_temp.step(state || ': changes a forum post', 't', $q$UPDATE forum_posts SET title = 'changed' WHERE id = {fp} RETURNING *$q$, want_update);
  PERFORM pg_temp.step(state || ': writes a comment', 't', $q$INSERT INTO forum_comments (post_id, author_id, content) VALUES ({fo}, {t}, 'new') RETURNING *$q$, want);
  PERFORM pg_temp.step(state || ': changes a comment', 't', $q$UPDATE forum_comments SET content = 'changed', edited_at = now() WHERE id = {fc} RETURNING *$q$, want_update);
  PERFORM pg_temp.step(state || ': makes a poll', 't', $q$INSERT INTO polls (channel_id, question, created_by) VALUES ({c}, 'new', {t}) RETURNING *$q$, want);
  PERFORM pg_temp.step(state || ': adds an answer to their poll', 't', $q$INSERT INTO poll_options (poll_id, text, position) VALUES ({tp}, 'new', 0) RETURNING *$q$, want);
  PERFORM pg_temp.step(state || ': starts the discussion of a board', 't', $q$SELECT public.discuss_board({bd}, 'words')$q$, want);
END $$;
SELECT pg_temp.cast_as('member'); SELECT pg_temp.writes('not muted', '1', '1');
SELECT pg_temp.cast_as('member'); SELECT pg_temp.muted('t'); SELECT pg_temp.writes('muted', '42501', '42501');
SELECT pg_temp.step('somebody else starts the discussion of the board', 'a', $q$SELECT public.discuss_board({bd}, 'words')$q$, '1');
SELECT pg_temp.step('muted: opens that discussion', 't', $q$SELECT public.discuss_board({bd}, 'words')$q$, '1');
SELECT pg_temp.holds('and nothing of theirs is in it', '(SELECT count(*) = 1 AND bool_and(p.created_by = {a}) FROM forum_posts p JOIN boards b ON b.discussion_id = p.id WHERE b.id = {bd})');
SELECT pg_temp.step('muted: still reads', 't', 'SELECT * FROM messages WHERE channel_id = {c}', '1');
SELECT pg_temp.step('muted: still reads the forum', 't', 'SELECT * FROM forum_posts WHERE space_id = {s}', '3');
SELECT pg_temp.step('muted: still votes', 't', 'INSERT INTO forum_post_votes (post_id, user_id, value) VALUES ({fo}, {t}, 1)', '1');
SELECT pg_temp.holds('and the vote counts', '(SELECT vote_score = 1 FROM forum_posts WHERE id = {fo})');
SELECT pg_temp.step('muted: deletes their comment', 't', 'UPDATE forum_comments SET is_deleted = true WHERE id = {fc}', '1');
SELECT pg_temp.step('muted: deletes their forum post', 't', 'UPDATE forum_posts SET is_deleted = true WHERE id = {fp}', '1');
SELECT pg_temp.step('muted: closes their poll', 't', 'UPDATE polls SET closed_at = now() WHERE id = {tp}', '1');
SELECT pg_temp.step('muted: deletes their message', 't', 'DELETE FROM messages WHERE id = {tm}', '1');
SELECT pg_temp.step('others write as before', 'a', $q$INSERT INTO messages (channel_id, author_id, content) VALUES ({c}, {a}, 'new')$q$, '1');
INSERT INTO members (server_id, user_id, role) VALUES (current_setting('t.x')::uuid, current_setting('t.t')::uuid, 'member');
SELECT pg_temp.step('muted there, writes in another space', 't', $q$INSERT INTO messages (channel_id, author_id, content) VALUES ({xc}, {t}, 'new')$q$, '1');
SELECT pg_temp.cast_as('member'); SELECT pg_temp.muted('t', interval '1 hour'); SELECT pg_temp.writes('muted for an hour', '42501', '42501');
SELECT pg_temp.cast_as('member'); SELECT pg_temp.muted('t', interval '-1 second'); SELECT pg_temp.writes('the mute ran out', '1', '1');
SELECT pg_temp.cast_as('member', 'moderator'); SELECT pg_temp.muted('t');
SELECT pg_temp.step('a muted moderator writes a message', 't', $q$INSERT INTO messages (channel_id, author_id, content) VALUES ({c}, {t}, 'new')$q$, '42501');
-- Leaving and coming back doesn't lift it.
SELECT pg_temp.cast_as('member', NULL); SELECT pg_temp.muted('t');
INSERT INTO members (server_id, user_id, role) VALUES (current_setting('t.s')::uuid, current_setting('t.t')::uuid, 'member');
SELECT pg_temp.step('back again and still muted', 't', $q$INSERT INTO messages (channel_id, author_id, content) VALUES ({c}, {t}, 'new')$q$, '42501');
-- The rules from before still hold next to it.
SELECT pg_temp.cast_as('member', NULL);
SELECT pg_temp.step('from outside: a message', 't', $q$INSERT INTO messages (channel_id, author_id, content) VALUES ({c}, {t}, 'new')$q$, '42501');
SELECT pg_temp.step('from outside: a forum post', 't', $q$INSERT INTO forum_posts (space_id, type, title, created_by) VALUES ({s}, 'thread', 'new', {t})$q$, '42501');
SELECT pg_temp.step('from outside: a comment', 't', $q$INSERT INTO forum_comments (post_id, author_id, content) VALUES ({fo}, {t}, 'new')$q$, '42501');
SELECT pg_temp.step('from outside: a poll', 't', $q$INSERT INTO polls (channel_id, question, created_by) VALUES ({c}, 'new', {t})$q$, '42501');
SELECT pg_temp.step('from outside: read messages', 't', 'SELECT * FROM messages WHERE channel_id = {c}', '0');

-- ── Kicking: as before ──────────────────────────────────────────────────────
SELECT pg_temp.cast_as('moderator', 'moderator'); SELECT pg_temp.step('a moderator kicks a moderator', 'a', 'DELETE FROM members WHERE server_id = {s} AND user_id = {t}', '0');
SELECT pg_temp.cast_as('member u', 'member'); SELECT pg_temp.step('Mute Members kicks nobody', 'a', 'DELETE FROM members WHERE server_id = {s} AND user_id = {t}', '0');
SELECT pg_temp.cast_as('moderator', 'member'); SELECT pg_temp.step('a moderator kicks a member', 'a', 'DELETE FROM members WHERE server_id = {s} AND user_id = {t}', '1');

-- ── Lifting bans ────────────────────────────────────────────────────────────
CREATE FUNCTION pg_temp.unbans(a text, want text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_temp.cast_as(a, NULL);
  INSERT INTO bans (server_id, user_id, banned_by) VALUES (current_setting('t.s')::uuid, current_setting('t.t')::uuid, current_setting('t.o')::uuid);
  PERFORM pg_temp.step(coalesce(a, 'an outsider') || ' lifts a ban', 'a', 'DELETE FROM bans WHERE server_id = {s} AND user_id = {t}', want);
END $$;
SELECT pg_temp.unbans('admin', '1');
SELECT pg_temp.unbans('member b', '1');
SELECT pg_temp.unbans('member n', '1');
SELECT pg_temp.unbans('member d', '1');
SELECT pg_temp.unbans('moderator', '0');
SELECT pg_temp.unbans('member', '0');
SELECT pg_temp.unbans('member u', '0');
SELECT pg_temp.unbans(NULL, '0');
SELECT pg_temp.cast_as('member n');
SELECT pg_temp.step('Manage Bans doesn''t ban', 'a', 'INSERT INTO bans (server_id, user_id, banned_by) VALUES ({s}, {t}, {a})', '42501');
SELECT pg_temp.step('the banned person lifts their own ban', 't', 'DELETE FROM bans WHERE server_id = {s}', '0');

-- ── Categories ──────────────────────────────────────────────────────────────
CREATE FUNCTION pg_temp.categories(a text, yes boolean) RETURNS void LANGUAGE plpgsql AS $$
DECLARE who text := coalesce(a, 'an outsider');
BEGIN
  PERFORM pg_temp.cast_as(a);
  PERFORM pg_temp.step(who || ' makes a category', 'a', $q$INSERT INTO channel_categories (id, server_id, name) VALUES ({cat2}, {s}, 'NEW')$q$, CASE WHEN yes THEN '1' ELSE '42501' END);
  PERFORM pg_temp.step(who || ' renames a category', 'a', $q$UPDATE channel_categories SET name = 'OTHER', position = 3 WHERE id = {cat}$q$, CASE WHEN yes THEN '1' ELSE '0' END);
  PERFORM pg_temp.step(who || ' deletes a category', 'a', 'DELETE FROM channel_categories WHERE id = {cat}', CASE WHEN yes THEN '1' ELSE '0' END);
  PERFORM pg_temp.holds(who || ': the channel stays, ' || CASE WHEN yes THEN 'without' ELSE 'in' END || ' the category', '(SELECT (category_id IS NULL) = ' || yes || ' FROM channels WHERE id = {c})');
END $$;
SELECT pg_temp.categories('admin', true);
SELECT pg_temp.categories('member g', true);
SELECT pg_temp.categories('member k', true);
SELECT pg_temp.categories('member d', true);
SELECT pg_temp.categories('moderator', false);
SELECT pg_temp.categories('member m', false);
SELECT pg_temp.categories('member', false);
SELECT pg_temp.categories(NULL, false);
SELECT pg_temp.cast_as('member g');
SELECT pg_temp.step('Manage Categories moves one to another space', 'a', 'UPDATE channel_categories SET server_id = {x} WHERE id = {cat}', '42501');
SELECT pg_temp.step('Manage Categories makes one in another space', 'a', $q$INSERT INTO channel_categories (server_id, name) VALUES ({x}, 'NEW')$q$, '42501');
SELECT pg_temp.step('Manage Categories changes no channel', 'a', $q$UPDATE channels SET name = 'changed' WHERE id = {c}$q$, '0');
SELECT pg_temp.step('members see the categories', 't', 'SELECT * FROM channel_categories WHERE server_id = {s}', '1');
SELECT pg_temp.step('signed out nobody does', 'anon', 'SELECT * FROM channel_categories WHERE server_id = {s}', '0');

-- ── Roles for new members ───────────────────────────────────────────────────
-- S: e and f are for new members, r isn't. W is open to everybody.
SELECT pg_temp.cast_as('member u', NULL);
INSERT INTO roles (id, server_id, name, permissions, is_default) VALUES
  (current_setting('t.e')::uuid, current_setting('t.s')::uuid, 'role e', 4297523456, true),
  (current_setting('t.f')::uuid, current_setting('t.s')::uuid, 'role f', 68719476736, true),
  (current_setting('t.r')::uuid, current_setting('t.w')::uuid, 'role r', 0, true);
SELECT pg_temp.holds('who was there before gets nothing', '(SELECT array_agg(role_id) = ARRAY[{u}::uuid] FROM user_roles ur JOIN roles r ON r.id = ur.role_id WHERE ur.user_id = {a} AND r.server_id = {s})');
INSERT INTO space_invite_codes (server_id, code) VALUES (current_setting('t.s')::uuid, 'code-074') ON CONFLICT (server_id) DO UPDATE SET code = 'code-074';
SELECT pg_temp.step('joins with a code', 't', $q$SELECT public.join_space('code-074')$q$, '1');
SELECT pg_temp.holds('and gets both roles for new members', $q$(SELECT array_agg(r.name ORDER BY r.name) = ARRAY['role e', 'role f'] FROM user_roles ur JOIN roles r ON r.id = ur.role_id WHERE ur.user_id = {t} AND r.server_id = {s})$q$);
SELECT pg_temp.step('joins again', 't', $q$SELECT public.join_space('code-074')$q$, '1');
SELECT pg_temp.step('leaves', 't', 'DELETE FROM members WHERE server_id = {s} AND user_id = {t}', '1');
SELECT pg_temp.holds('and loses them', '(SELECT count(*) = 0 FROM user_roles ur JOIN roles r ON r.id = ur.role_id WHERE ur.user_id = {t} AND r.server_id = {s})');
SELECT pg_temp.step('joins an open space', 't', $q$INSERT INTO members (server_id, user_id, role) VALUES ({w}, {t}, 'member')$q$, '1');
SELECT pg_temp.holds('and gets its role, only that one', '(SELECT array_agg(r.id) = ARRAY[{r}::uuid] FROM user_roles ur JOIN roles r ON r.id = ur.role_id WHERE ur.user_id = {t} AND r.server_id IN ({w}, {s}))');
SELECT pg_temp.step('gives themselves another role', 't', 'INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {e})', '42501');

-- ── New accounts ────────────────────────────────────────────────────────────
-- account: creates one like Supabase Auth does; want is the username, or the
-- SQLSTATE of the refusal. {id} in want stands for the last 8 digits of the id.
CREATE FUNCTION pg_temp.account(name text, who text, email text, meta jsonb, want text, want_name text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
DECLARE got text; got_name text; v_id text := current_setting('t.' || who);
BEGIN
  BEGIN
    INSERT INTO auth.users (id, instance_id, aud, role, email, raw_user_meta_data, raw_app_meta_data, created_at, updated_at)
    VALUES (v_id::uuid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', email, meta, '{}', now(), now());
    SELECT p.username, p.display_name INTO got, got_name FROM profiles p WHERE p.id = v_id::uuid;
  EXCEPTION WHEN OTHERS THEN got := SQLSTATE;
  END;
  INSERT INTO pg_temp.results VALUES (format('new account: %s [%s]', name, want),
    got = replace(want, '{id}', right(v_id, 8)) AND (want_name IS NULL OR got_name = want_name), format('%s / %s', got, got_name));
END $$;
SELECT pg_temp.account('the login name at GitHub, not the address', 'u1', 't074secret@example.test', '{"user_name": "t074-sam", "preferred_username": "t074-sam", "full_name": "Sam Example", "name": "Sam Example"}', 't074_sam', 'Sam Example');
SELECT pg_temp.account('the same name once more', 'u2', 't074secret@example.org', '{"user_name": "t074.sam"}', 't074_sam_{id}', 't074_sam');
SELECT pg_temp.account('39 characters', 'u3', 'a@example.test', '{"user_name": "t074-abcdefghijklmnopqrstuvwxyz-01234567"}', 't074_abcdefghijklmnopqrstuvwxyz');
SELECT pg_temp.account('39 characters, taken', 'u4', 'b@example.test', '{"user_name": "t074-abcdefghijklmnopqrstuvwxyz-98765432"}', 't074_abcdefghijklmnopqr_{id}');
SELECT pg_temp.account('two characters: the full name instead', 'u5', 't074secret2@example.test', '{"user_name": "ab", "full_name": "T074 Áb Cd"}', 'T074_b_Cd', 'T074 Áb Cd');
SELECT pg_temp.account('a name of 60 characters', 'u6', NULL, jsonb_build_object('user_name', 't074-long', 'full_name', repeat('long name ', 6)), 't074_long', left(repeat('long name ', 6), 48));
SELECT pg_temp.account('nothing usable', 'u7', NULL, '{"user_name": "--", "full_name": "漢字"}', 'user_00000000', '漢字');
SELECT pg_temp.account('no details at all: the address', 'u8', 't074.only.mail@example.test', NULL, 't074_only_mail', 't074_only_mail');
SELECT pg_temp.account('a name chosen in the form', 'u9', 't074secret3@example.test', '{"username": "t074_chosen"}', 't074_chosen', 't074_chosen');
SELECT pg_temp.account('a chosen name that is taken', 'ua', 't074secret4@example.test', '{"username": "t074_chosen"}', '23505');
SELECT pg_temp.account('a chosen name that isn''t allowed', 'ua', 't074secret4@example.test', '{"username": "no spaces"}', '23514');

-- Whatever writes into these tables for a person has to ask about the mute.
SELECT pg_temp.holds('no other function writes messages, posts, comments or polls', $q$(SELECT array_agg(p.proname::text ORDER BY p.proname) = ARRAY['discuss_board'] FROM pg_proc p
  WHERE p.pronamespace IN ('public'::regnamespace, 'private'::regnamespace) AND p.prosrc ~* 'insert\s+into\s+(public\.)?(messages|forum_posts|forum_comments|polls|poll_options)\M')$q$);

-- ── The helpers ─────────────────────────────────────────────────────────────
SELECT pg_temp.holds('anon calls none of the helpers', $q$NOT EXISTS (SELECT 1 FROM pg_proc WHERE pronamespace = 'private'::regnamespace
  AND proname IN ('can_sanction', 'can_kick', 'can_mute', 'is_muted', 'can_manage_categories', 'give_default_roles') AND has_function_privilege('anon', oid, 'EXECUTE'))$q$);
SELECT pg_temp.holds('nobody signed in calls handle_new_user or give_default_roles', $q$NOT has_function_privilege('authenticated', 'public.handle_new_user()', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'private.give_default_roles()', 'EXECUTE') AND has_function_privilege('supabase_auth_admin', 'public.handle_new_user()', 'EXECUTE')$q$);

\o
SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name || (CASE WHEN ok THEN '' ELSE ' got ' || coalesce(got, 'null') END) FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END) FROM pg_temp.results;
ROLLBACK;
