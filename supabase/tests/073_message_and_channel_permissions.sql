-- Regression suite for migration 073 (extra roles for messages and channels,
-- what can be changed of both, deleting polls and events).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 073,
-- then acts as real `anon` / `authenticated` users (forged request.jwt.claims).
--
-- Local stack:
--
--   docker cp supabase/migrations/073_message_and_channel_permissions.sql supabase_db_protocode-chat:/tmp/073.sql
--   docker cp supabase/tests/073_message_and_channel_permissions.sql      supabase_db_protocode-chat:/tmp/t073.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t073.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where it is already applied,
-- drop the \i line. Anywhere other than a local stack, run it only as a
-- rolled-back dry run.
--
-- Requires a database at 072 with at least three profiles.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

\i /tmp/073.sql

CREATE TABLE pg_temp.results (name text, ok boolean, got text);

-- ── Fixtures (as postgres, all rolled back) ────────────────────────────────
-- O owns the private spaces S and X. A acts, T is a plain member of S. A owns
-- the space N and isn't in X. cast_as() gives A a new standing before each group.
SELECT NULL FROM set_config('t.o', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.a', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id OFFSET 1 LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.t', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id OFFSET 2 LIMIT 1), ''), true);
DO $$
BEGIN
  IF current_setting('t.o') = '' OR current_setting('t.a') = '' OR current_setting('t.t') = '' THEN
    RAISE EXCEPTION 'fixtures: need three profiles';
  END IF;
END $$;
SELECT NULL FROM (VALUES ('s', 'a001'), ('n', 'a002'), ('x', 'a003'), ('c', 'a011'), ('c2', 'a012'), ('nc', 'a013'), ('xc', 'a014'), ('cat', 'a021'),
  ('g', 'b001'), ('h', 'b002'), ('d', 'b003'), ('p', 'b004'),
  ('tm', 'c001'), ('am', 'c002'), ('xm', 'c003'), ('fp', 'c004'),
  ('tp', 'd001'), ('tq', 'd002'), ('ap', 'd003'), ('tp1', 'd011'), ('oe', 'd021'), ('ae', 'd022')) AS v(k, n),
  LATERAL set_config('t.' || v.k, '00000000-0000-0000-0000-00000236' || v.n, true);
INSERT INTO servers (id, name, description, owner_id, visibility) VALUES
  (current_setting('t.s')::uuid, 'fixture-073', 'd', current_setting('t.o')::uuid, 'private'),
  (current_setting('t.n')::uuid, 'fixture-073 of A', 'd', current_setting('t.a')::uuid, 'private'),
  (current_setting('t.x')::uuid, 'fixture-073 other', 'd', current_setting('t.o')::uuid, 'private');
INSERT INTO members (server_id, user_id, role) VALUES
  (current_setting('t.n')::uuid, current_setting('t.a')::uuid, 'owner'), (current_setting('t.x')::uuid, current_setting('t.o')::uuid, 'owner');
INSERT INTO channel_categories (id, server_id, name) VALUES (current_setting('t.cat')::uuid, current_setting('t.s')::uuid, 'CAT');
INSERT INTO forum_posts (id, space_id, type, title, created_by) VALUES (current_setting('t.fp')::uuid, current_setting('t.s')::uuid, 'thread', 'fp', current_setting('t.o')::uuid);
INSERT INTO roles (id, server_id, name, permissions) VALUES
  (current_setting('t.g')::uuid, current_setting('t.s')::uuid, 'role g', 1048576),
  (current_setting('t.h')::uuid, current_setting('t.s')::uuid, 'role h', 512),
  (current_setting('t.d')::uuid, current_setting('t.s')::uuid, 'role d', 1099511627776),
  (current_setting('t.p')::uuid, current_setting('t.s')::uuid, 'role p', 68719476736);

-- cast_as: everything starts over, and A gets this standing: a base role, then
-- a letter for a role of the space. NULL leaves A outside, with what A wrote.
--   g "Manage Messages"   h "Manage Channels"   d "Administrator"   p "Publish Boards"
-- Channels c and c2 of S, nc of N, xc of X. Messages: tm by T and am by A in c,
-- xm by O in xc. Polls of c: tp and the closed tq by T, ap by A; T voted in tp.
-- Events of S: oe by O, ae by A; T replied to oe.
CREATE FUNCTION pg_temp.cast_as(a text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE s uuid := current_setting('t.s')::uuid; o uuid := current_setting('t.o')::uuid; c uuid := current_setting('t.c')::uuid;
  t uuid := current_setting('t.t')::uuid; me uuid := current_setting('t.a')::uuid;
BEGIN
  DELETE FROM channels WHERE server_id IN (s, current_setting('t.n')::uuid, current_setting('t.x')::uuid);
  DELETE FROM events WHERE server_id = s;
  DELETE FROM members WHERE server_id = s;
  INSERT INTO members (server_id, user_id, role) VALUES (s, o, 'owner'), (s, t, 'member');
  IF a IS NOT NULL THEN
    INSERT INTO members (server_id, user_id, role) VALUES (s, me, split_part(a, ' ', 1));
    IF split_part(a, ' ', 2) <> '' THEN
      INSERT INTO user_roles (user_id, role_id) VALUES (me, current_setting('t.' || split_part(a, ' ', 2))::uuid);
    END IF;
  END IF;
  INSERT INTO channels (id, server_id, name, type, position) VALUES
    (c, s, 'one', 'text', 0), (current_setting('t.c2')::uuid, s, 'two', 'text', 1),
    (current_setting('t.nc')::uuid, current_setting('t.n')::uuid, 'mine', 'text', 0),
    (current_setting('t.xc')::uuid, current_setting('t.x')::uuid, 'other', 'text', 0);
  INSERT INTO messages (id, channel_id, author_id, content) VALUES
    (current_setting('t.tm')::uuid, c, t, 'by T'), (current_setting('t.am')::uuid, c, me, 'by A'),
    (current_setting('t.xm')::uuid, current_setting('t.xc')::uuid, o, 'by O');
  INSERT INTO polls (id, channel_id, question, created_by, closed_at) VALUES
    (current_setting('t.tp')::uuid, c, 'tp', t, NULL), (current_setting('t.tq')::uuid, c, 'tq', t, now()),
    (current_setting('t.ap')::uuid, c, 'ap', me, NULL);
  INSERT INTO poll_options (id, poll_id, text) VALUES (current_setting('t.tp1')::uuid, current_setting('t.tp')::uuid, 'tp1');
  INSERT INTO poll_votes (poll_id, user_id, option_id) VALUES (current_setting('t.tp')::uuid, t, current_setting('t.tp1')::uuid);
  INSERT INTO events (id, server_id, title, start_at, created_by) VALUES
    (current_setting('t.oe')::uuid, s, 'oe', now(), o), (current_setting('t.ae')::uuid, s, 'ae', now(), me);
  INSERT INTO event_rsvps (event_id, user_id, status) VALUES (current_setting('t.oe')::uuid, t, 'going');
END $$;

-- step: run a statement as o, a, t or anon and compare the outcome: the number
-- of rows, or the SQLSTATE of the refusal. Accepted changes stay until the next
-- cast_as. In stmt, {x} is the id of x.
CREATE FUNCTION pg_temp.fill(stmt text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE k text;
BEGIN
  FOREACH k IN ARRAY ARRAY['s', 'n', 'x', 'c', 'c2', 'nc', 'xc', 'cat', 'g', 'h', 'd', 'p', 'tm', 'am', 'xm', 'fp',
    'tp', 'tq', 'ap', 'tp1', 'oe', 'ae', 'o', 'a', 't'] LOOP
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

-- ── Messages of others ─────────────────────────────────────────────────────────
SELECT pg_temp.cast_as('member g');
SELECT pg_temp.step('Manage Messages pins a message of somebody else', 'a', $q$UPDATE messages SET is_pinned = true WHERE id = {tm} RETURNING *$q$, '1');
SELECT pg_temp.step('Manage Messages makes a forum post of it: it is kept', 'a', $q$UPDATE messages SET expires_at = NULL, forum_post_id = {fp} WHERE id = {tm}$q$, '1');
SELECT pg_temp.step('Manage Messages changes the text', 'a', $q$UPDATE messages SET content = 'changed' WHERE id = {tm}$q$, '42501');
SELECT pg_temp.step('Manage Messages marks it as changed', 'a', $q$UPDATE messages SET edited_at = now() WHERE id = {tm}$q$, '42501');
SELECT pg_temp.step('Manage Messages changes the text while pinning', 'a', $q$UPDATE messages SET is_pinned = false, content = 'changed' WHERE id = {tm}$q$, '42501');
SELECT pg_temp.step('Manage Messages deletes it', 'a', $q$DELETE FROM messages WHERE id = {tm}$q$, '1');
SELECT pg_temp.cast_as('moderator');
SELECT pg_temp.step('a moderator pins a message of somebody else', 'a', $q$UPDATE messages SET is_pinned = true WHERE id = {tm} RETURNING *$q$, '1');
SELECT pg_temp.step('a moderator makes a forum post of it: it is kept', 'a', $q$UPDATE messages SET expires_at = NULL, forum_post_id = {fp} WHERE id = {tm}$q$, '1');
SELECT pg_temp.step('a moderator changes the text', 'a', $q$UPDATE messages SET content = 'changed' WHERE id = {tm}$q$, '42501');
SELECT pg_temp.step('a moderator marks it as changed', 'a', $q$UPDATE messages SET edited_at = now() WHERE id = {tm}$q$, '42501');
SELECT pg_temp.step('a moderator changes the text while pinning', 'a', $q$UPDATE messages SET is_pinned = false, content = 'changed' WHERE id = {tm}$q$, '42501');
SELECT pg_temp.step('a moderator deletes it', 'a', $q$DELETE FROM messages WHERE id = {tm}$q$, '1');
SELECT pg_temp.cast_as('admin');
SELECT pg_temp.step('an admin pins a message of somebody else', 'a', $q$UPDATE messages SET is_pinned = true WHERE id = {tm} RETURNING *$q$, '1');
SELECT pg_temp.step('an admin makes a forum post of it: it is kept', 'a', $q$UPDATE messages SET expires_at = NULL, forum_post_id = {fp} WHERE id = {tm}$q$, '1');
SELECT pg_temp.step('an admin changes the text', 'a', $q$UPDATE messages SET content = 'changed' WHERE id = {tm}$q$, '42501');
SELECT pg_temp.step('an admin marks it as changed', 'a', $q$UPDATE messages SET edited_at = now() WHERE id = {tm}$q$, '42501');
SELECT pg_temp.step('an admin changes the text while pinning', 'a', $q$UPDATE messages SET is_pinned = false, content = 'changed' WHERE id = {tm}$q$, '42501');
SELECT pg_temp.step('an admin deletes it', 'a', $q$DELETE FROM messages WHERE id = {tm}$q$, '1');
SELECT pg_temp.cast_as('member d');
SELECT pg_temp.step('an administrator pins a message of somebody else', 'a', $q$UPDATE messages SET is_pinned = true WHERE id = {tm} RETURNING *$q$, '1');
SELECT pg_temp.step('an administrator makes a forum post of it: it is kept', 'a', $q$UPDATE messages SET expires_at = NULL, forum_post_id = {fp} WHERE id = {tm}$q$, '1');
SELECT pg_temp.step('an administrator changes the text', 'a', $q$UPDATE messages SET content = 'changed' WHERE id = {tm}$q$, '42501');
SELECT pg_temp.step('an administrator marks it as changed', 'a', $q$UPDATE messages SET edited_at = now() WHERE id = {tm}$q$, '42501');
SELECT pg_temp.step('an administrator changes the text while pinning', 'a', $q$UPDATE messages SET is_pinned = false, content = 'changed' WHERE id = {tm}$q$, '42501');
SELECT pg_temp.step('an administrator deletes it', 'a', $q$DELETE FROM messages WHERE id = {tm}$q$, '1');
SELECT pg_temp.cast_as('member g');
SELECT pg_temp.step('Manage Messages unpins', 'a', $q$UPDATE messages SET is_pinned = false WHERE id = {tm}$q$, '1');
SELECT pg_temp.step('Manage Messages writes the same text again', 'a', $q$UPDATE messages SET is_pinned = true, content = content WHERE id = {tm}$q$, '1');
SELECT pg_temp.step('Manage Messages pins in a space they are not in', 'a', $q$UPDATE messages SET is_pinned = true WHERE id = {xm} RETURNING *$q$, '0');
SELECT pg_temp.step('Manage Messages deletes in a space they are not in', 'a', $q$DELETE FROM messages WHERE id = {xm}$q$, '0');
SELECT pg_temp.step('Manage Messages moves a message to another channel', 'a', $q$UPDATE messages SET channel_id = {c2} WHERE id = {tm}$q$, '42501');
SELECT pg_temp.step('Manage Messages makes it a message of somebody else', 'a', $q$UPDATE messages SET author_id = {a} WHERE id = {tm}$q$, '42501');
SELECT pg_temp.cast_as('member');
SELECT pg_temp.step('a member pins a message of somebody else', 'a', $q$UPDATE messages SET is_pinned = true WHERE id = {tm} RETURNING *$q$, '0');
SELECT pg_temp.step('a member changes it', 'a', $q$UPDATE messages SET content = 'changed' WHERE id = {tm}$q$, '0');
SELECT pg_temp.step('a member deletes it', 'a', $q$DELETE FROM messages WHERE id = {tm}$q$, '0');
SELECT pg_temp.cast_as('member h');
SELECT pg_temp.step('Manage Channels pins a message of somebody else', 'a', $q$UPDATE messages SET is_pinned = true WHERE id = {tm} RETURNING *$q$, '0');
SELECT pg_temp.step('Manage Channels changes it', 'a', $q$UPDATE messages SET content = 'changed' WHERE id = {tm}$q$, '0');
SELECT pg_temp.step('Manage Channels deletes it', 'a', $q$DELETE FROM messages WHERE id = {tm}$q$, '0');
SELECT pg_temp.cast_as('member p');
SELECT pg_temp.step('another role pins a message of somebody else', 'a', $q$UPDATE messages SET is_pinned = true WHERE id = {tm} RETURNING *$q$, '0');
SELECT pg_temp.step('another role changes it', 'a', $q$UPDATE messages SET content = 'changed' WHERE id = {tm}$q$, '0');
SELECT pg_temp.step('another role deletes it', 'a', $q$DELETE FROM messages WHERE id = {tm}$q$, '0');

-- ── Own messages ───────────────────────────────────────────────────────────────
SELECT pg_temp.cast_as('member');
SELECT pg_temp.step('the author changes the text', 'a', $q$UPDATE messages SET content = 'changed', edited_at = now() WHERE id = {am} RETURNING *$q$, '1');
SELECT pg_temp.step('the author moves it to another channel', 'a', $q$UPDATE messages SET channel_id = {c2} WHERE id = {am}$q$, '42501');
SELECT pg_temp.step('the author moves it to a channel of another space', 'a', $q$UPDATE messages SET channel_id = {nc} WHERE id = {am}$q$, '42501');
SELECT pg_temp.step('the author changes its date', 'a', $q$UPDATE messages SET created_at = '2020-01-01' WHERE id = {am}$q$, '42501');
SELECT pg_temp.step('the author deletes it', 'a', $q$DELETE FROM messages WHERE id = {am}$q$, '1');
SELECT pg_temp.cast_as(NULL);
SELECT pg_temp.step('outside: changes an old message', 'a', $q$UPDATE messages SET content = 'changed' WHERE id = {am}$q$, '0');
SELECT pg_temp.step('outside: deletes a message', 'a', $q$DELETE FROM messages WHERE id = {tm}$q$, '0');
SELECT pg_temp.step('signed out: changes a message', 'anon', $q$UPDATE messages SET content = 'changed' WHERE id = {tm}$q$, '42501');
SELECT pg_temp.step('signed out: deletes a message', 'anon', $q$DELETE FROM messages WHERE id = {tm}$q$, '0');

-- ── Channels ───────────────────────────────────────────────────────────────────
SELECT pg_temp.cast_as('member h');
SELECT pg_temp.step('Manage Channels makes a channel', 'a', $q$INSERT INTO channels (server_id, name, description, category_id) VALUES ({s}, 'new', '', {cat}) RETURNING *$q$, '1');
SELECT pg_temp.step('Manage Channels changes a channel', 'a', $q$UPDATE channels SET name = 'renamed', description = 'd', slowmode_seconds = 5 WHERE id = {c} RETURNING *$q$, '1');
SELECT pg_temp.step('Manage Channels orders channels', 'a', $q$UPDATE channels SET position = 7, category_id = {cat} WHERE id = {c2} RETURNING *$q$, '1');
SELECT pg_temp.step('Manage Channels moves a channel to their own space', 'a', $q$UPDATE channels SET server_id = {n} WHERE id = {c}$q$, '42501');
SELECT pg_temp.step('Manage Channels deletes a channel', 'a', $q$DELETE FROM channels WHERE id = {c}$q$, '1');
SELECT pg_temp.cast_as('admin');
SELECT pg_temp.step('an admin makes a channel', 'a', $q$INSERT INTO channels (server_id, name, description, category_id) VALUES ({s}, 'new', '', {cat}) RETURNING *$q$, '1');
SELECT pg_temp.step('an admin changes a channel', 'a', $q$UPDATE channels SET name = 'renamed', description = 'd', slowmode_seconds = 5 WHERE id = {c} RETURNING *$q$, '1');
SELECT pg_temp.step('an admin orders channels', 'a', $q$UPDATE channels SET position = 7, category_id = {cat} WHERE id = {c2} RETURNING *$q$, '1');
SELECT pg_temp.step('an admin moves a channel to their own space', 'a', $q$UPDATE channels SET server_id = {n} WHERE id = {c}$q$, '42501');
SELECT pg_temp.step('an admin deletes a channel', 'a', $q$DELETE FROM channels WHERE id = {c}$q$, '1');
SELECT pg_temp.cast_as('member d');
SELECT pg_temp.step('an administrator makes a channel', 'a', $q$INSERT INTO channels (server_id, name, description, category_id) VALUES ({s}, 'new', '', {cat}) RETURNING *$q$, '1');
SELECT pg_temp.step('an administrator changes a channel', 'a', $q$UPDATE channels SET name = 'renamed', description = 'd', slowmode_seconds = 5 WHERE id = {c} RETURNING *$q$, '1');
SELECT pg_temp.step('an administrator orders channels', 'a', $q$UPDATE channels SET position = 7, category_id = {cat} WHERE id = {c2} RETURNING *$q$, '1');
SELECT pg_temp.step('an administrator moves a channel to their own space', 'a', $q$UPDATE channels SET server_id = {n} WHERE id = {c}$q$, '42501');
SELECT pg_temp.step('an administrator deletes a channel', 'a', $q$DELETE FROM channels WHERE id = {c}$q$, '1');
SELECT pg_temp.holds('its messages and polls went with it', $q$NOT EXISTS (SELECT 1 FROM messages WHERE id = {tm}) AND NOT EXISTS (SELECT 1 FROM polls WHERE id = {tp})$q$);
SELECT pg_temp.cast_as('member h');
SELECT pg_temp.step('Manage Channels makes a channel in a space they are not in', 'a', $q$INSERT INTO channels (server_id, name) VALUES ({x}, 'new')$q$, '42501');
SELECT pg_temp.step('Manage Channels changes a channel in a space they are not in', 'a', $q$UPDATE channels SET name = 'renamed' WHERE id = {xc}$q$, '0');
SELECT pg_temp.step('Manage Channels deletes a channel in a space they are not in', 'a', $q$DELETE FROM channels WHERE id = {xc}$q$, '0');
SELECT pg_temp.step('Manage Channels changes which channel is the first', 'a', $q$UPDATE channels SET is_default = true WHERE id = {c}$q$, '42501');
SELECT pg_temp.cast_as('member');
SELECT pg_temp.step('a member makes a channel', 'a', $q$INSERT INTO channels (server_id, name, description, category_id) VALUES ({s}, 'new', '', {cat}) RETURNING *$q$, '42501');
SELECT pg_temp.step('a member changes a channel', 'a', $q$UPDATE channels SET name = 'renamed', description = 'd', slowmode_seconds = 5 WHERE id = {c} RETURNING *$q$, '0');
SELECT pg_temp.step('a member deletes a channel', 'a', $q$DELETE FROM channels WHERE id = {c}$q$, '0');
SELECT pg_temp.cast_as('member g');
SELECT pg_temp.step('Manage Messages makes a channel', 'a', $q$INSERT INTO channels (server_id, name, description, category_id) VALUES ({s}, 'new', '', {cat}) RETURNING *$q$, '42501');
SELECT pg_temp.step('Manage Messages changes a channel', 'a', $q$UPDATE channels SET name = 'renamed', description = 'd', slowmode_seconds = 5 WHERE id = {c} RETURNING *$q$, '0');
SELECT pg_temp.step('Manage Messages deletes a channel', 'a', $q$DELETE FROM channels WHERE id = {c}$q$, '0');
SELECT pg_temp.cast_as('moderator');
SELECT pg_temp.step('a moderator makes a channel', 'a', $q$INSERT INTO channels (server_id, name, description, category_id) VALUES ({s}, 'new', '', {cat}) RETURNING *$q$, '42501');
SELECT pg_temp.step('a moderator changes a channel', 'a', $q$UPDATE channels SET name = 'renamed', description = 'd', slowmode_seconds = 5 WHERE id = {c} RETURNING *$q$, '0');
SELECT pg_temp.step('a moderator deletes a channel', 'a', $q$DELETE FROM channels WHERE id = {c}$q$, '0');
SELECT pg_temp.cast_as(NULL);
SELECT pg_temp.step('outside: somebody makes a channel', 'a', $q$INSERT INTO channels (server_id, name, description, category_id) VALUES ({s}, 'new', '', {cat}) RETURNING *$q$, '42501');
SELECT pg_temp.step('outside: somebody changes a channel', 'a', $q$UPDATE channels SET name = 'renamed', description = 'd', slowmode_seconds = 5 WHERE id = {c} RETURNING *$q$, '0');
SELECT pg_temp.step('outside: somebody deletes a channel', 'a', $q$DELETE FROM channels WHERE id = {c}$q$, '0');
SELECT pg_temp.step('signed out: makes a channel', 'anon', $q$INSERT INTO channels (server_id, name, description, category_id) VALUES ({s}, 'new', '', {cat}) RETURNING *$q$, '42501');
SELECT pg_temp.step('signed out: changes a channel', 'anon', $q$UPDATE channels SET name = 'renamed', description = 'd', slowmode_seconds = 5 WHERE id = {c} RETURNING *$q$, '42501');
SELECT pg_temp.step('signed out: deletes a channel', 'anon', $q$DELETE FROM channels WHERE id = {c}$q$, '0');

-- ── Deleting polls and events ──────────────────────────────────────────────────
SELECT pg_temp.cast_as('member');
SELECT pg_temp.step('a member deletes the poll of somebody else', 'a', $q$DELETE FROM polls WHERE id = {tp}$q$, '0');
SELECT pg_temp.step('a member deletes the event of somebody else', 'a', $q$DELETE FROM events WHERE id = {oe}$q$, '0');
SELECT pg_temp.step('the author deletes a poll', 't', $q$DELETE FROM polls WHERE id = {tp}$q$, '1');
SELECT pg_temp.step('the author deletes a closed poll', 't', $q$DELETE FROM polls WHERE id = {tq}$q$, '1');
SELECT pg_temp.holds('answers and votes went with it', $q$NOT EXISTS (SELECT 1 FROM poll_options WHERE poll_id = {tp}) AND NOT EXISTS (SELECT 1 FROM poll_votes WHERE poll_id = {tp})$q$);
SELECT pg_temp.step('somebody who is no moderator any more deletes their event', 'a', $q$DELETE FROM events WHERE id = {ae}$q$, '1');
SELECT pg_temp.cast_as('moderator');
SELECT pg_temp.step('a moderator deletes the poll of somebody else', 'a', $q$DELETE FROM polls WHERE id = {tp}$q$, '1');
SELECT pg_temp.step('a moderator deletes the event of somebody else', 'a', $q$DELETE FROM events WHERE id = {oe}$q$, '1');
SELECT pg_temp.cast_as('member g');
SELECT pg_temp.step('Manage Messages deletes the poll of somebody else', 'a', $q$DELETE FROM polls WHERE id = {tp}$q$, '1');
SELECT pg_temp.step('Manage Messages deletes the event of somebody else', 'a', $q$DELETE FROM events WHERE id = {oe}$q$, '1');
SELECT pg_temp.cast_as('member d');
SELECT pg_temp.step('an administrator deletes the poll of somebody else', 'a', $q$DELETE FROM polls WHERE id = {tp}$q$, '1');
SELECT pg_temp.step('an administrator deletes the event of somebody else', 'a', $q$DELETE FROM events WHERE id = {oe}$q$, '1');
SELECT pg_temp.holds('the replies went with it', $q$NOT EXISTS (SELECT 1 FROM event_rsvps WHERE event_id = {oe})$q$);
SELECT pg_temp.cast_as('member h');
SELECT pg_temp.step('Manage Channels deletes the poll of somebody else', 'a', $q$DELETE FROM polls WHERE id = {tp}$q$, '0');
SELECT pg_temp.step('Manage Channels deletes the event of somebody else', 'a', $q$DELETE FROM events WHERE id = {oe}$q$, '0');
SELECT pg_temp.cast_as(NULL);
SELECT pg_temp.step('outside: deletes their own old poll', 'a', $q$DELETE FROM polls WHERE id = {ap}$q$, '0');
SELECT pg_temp.step('outside: deletes their own old event', 'a', $q$DELETE FROM events WHERE id = {ae}$q$, '0');
SELECT pg_temp.step('signed out: deletes a poll', 'anon', $q$DELETE FROM polls WHERE id = {tp}$q$, '0');
SELECT pg_temp.step('signed out: deletes an event', 'anon', $q$DELETE FROM events WHERE id = {oe}$q$, '0');

-- ── The rules of 072, with the new helper ──────────────────────────────────────
SELECT pg_temp.cast_as('moderator');
SELECT pg_temp.step('a moderator closes the poll of somebody else', 'a', $q$UPDATE polls SET closed_at = now() WHERE id = {tp}$q$, '1');
SELECT pg_temp.step('a moderator makes an event', 'a', $q$INSERT INTO events (server_id, title, start_at, created_by) VALUES ({s}, 'x', now(), {a})$q$, '1');
SELECT pg_temp.cast_as('member g');
SELECT pg_temp.step('Manage Messages closes the poll of somebody else', 'a', $q$UPDATE polls SET closed_at = now() WHERE id = {tp}$q$, '1');
SELECT pg_temp.step('Manage Messages makes an event', 'a', $q$INSERT INTO events (server_id, title, start_at, created_by) VALUES ({s}, 'x', now(), {a})$q$, '1');
SELECT pg_temp.cast_as('member h');
SELECT pg_temp.step('Manage Channels closes the poll of somebody else', 'a', $q$UPDATE polls SET closed_at = now() WHERE id = {tp}$q$, '0');
SELECT pg_temp.step('Manage Channels makes an event', 'a', $q$INSERT INTO events (server_id, title, start_at, created_by) VALUES ({s}, 'x', now(), {a})$q$, '42501');
SELECT pg_temp.cast_as('member');
SELECT pg_temp.step('a member closes the poll of somebody else', 'a', $q$UPDATE polls SET closed_at = now() WHERE id = {tp}$q$, '0');
SELECT pg_temp.step('a member makes an event', 'a', $q$INSERT INTO events (server_id, title, start_at, created_by) VALUES ({s}, 'x', now(), {a})$q$, '42501');

-- ── Grants ─────────────────────────────────────────────────────────────────────
SELECT pg_temp.holds('the helpers are closed to signed-out visitors', $q$(SELECT count(*) = 2 AND bool_and(NOT has_function_privilege('anon', p.oid, 'EXECUTE') AND has_function_privilege('authenticated', p.oid, 'EXECUTE')) FROM pg_proc p WHERE p.pronamespace = 'private'::regnamespace AND p.proname IN ('can_moderate', 'can_manage_channels'))$q$);
SELECT pg_temp.holds('of a message, only these columns can be changed', $q$(SELECT array_agg(attname::text ORDER BY attname) = ARRAY['content', 'edited_at', 'expires_at', 'forum_post_id', 'is_pinned'] FROM pg_attribute WHERE attrelid = 'messages'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('authenticated', attrelid, attnum, 'UPDATE')) AND NOT has_any_column_privilege('anon', 'messages', 'UPDATE')$q$);
SELECT pg_temp.holds('of a channel, only these columns can be changed', $q$(SELECT array_agg(attname::text ORDER BY attname) = ARRAY['category_id', 'description', 'name', 'position', 'slowmode_seconds'] FROM pg_attribute WHERE attrelid = 'channels'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('authenticated', attrelid, attnum, 'UPDATE')) AND NOT has_any_column_privilege('anon', 'channels', 'UPDATE')$q$);
\o

SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name || (CASE WHEN ok THEN '' ELSE ' -> ' || coalesce(got, 'null') END) FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END)
FROM pg_temp.results;
ROLLBACK;
