-- Regression suite for migration 072 (writing polls, votes, events and replies;
-- giving roles to members).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 072,
-- then acts as real `anon` / `authenticated` users (forged request.jwt.claims).
--
-- Local stack:
--
--   docker cp supabase/migrations/072_poll_and_event_rules.sql supabase_db_protocode-chat:/tmp/072.sql
--   docker cp supabase/tests/072_poll_and_event_rules.sql      supabase_db_protocode-chat:/tmp/t072.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t072.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where it is already applied,
-- drop the \i line. Anywhere other than a local stack, run it only as a
-- rolled-back dry run.
--
-- Requires a database at 071 with at least three profiles.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

\i /tmp/072.sql

CREATE TABLE pg_temp.results (name text, ok boolean, got text);

-- ── Fixtures (as postgres, all rolled back) ────────────────────────────────
-- O owns the private space S and the space N, where nobody else is. T is a plain
-- member of S. A acts; cast_as() gives A a new standing before each group.
SELECT NULL FROM set_config('t.o', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.a', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id OFFSET 1 LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.t', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id OFFSET 2 LIMIT 1), ''), true);
DO $$
BEGIN
  IF current_setting('t.o') = '' OR current_setting('t.a') = '' OR current_setting('t.t') = '' THEN
    RAISE EXCEPTION 'fixtures: need three profiles';
  END IF;
END $$;
SELECT NULL FROM (VALUES ('s', 'a001'), ('n', 'a002'), ('c', 'a003'), ('c2', 'a004'), ('nc', 'a005'),
  ('g', 'b001'), ('d', 'b002'), ('p', 'b003'), ('r', 'b004'),
  ('tp', 'c001'), ('tp1', 'c011'), ('tp2', 'c012'), ('tq', 'c002'), ('tq1', 'c021'), ('tq2', 'c022'),
  ('ap', 'c003'), ('ap1', 'c031'), ('ap2', 'c032'), ('np', 'c004'), ('np1', 'c041'),
  ('e', 'd001'), ('ne', 'd002')) AS v(k, n),
  LATERAL set_config('t.' || v.k, '00000000-0000-0000-0000-00000235' || v.n, true);
INSERT INTO servers (id, name, description, owner_id, visibility) VALUES
  (current_setting('t.s')::uuid, 'fixture-072', 'd', current_setting('t.o')::uuid, 'private'),
  (current_setting('t.n')::uuid, 'fixture-072 other', 'd', current_setting('t.o')::uuid, 'private');
INSERT INTO channels (id, server_id, name, type, position) VALUES
  (current_setting('t.c')::uuid, current_setting('t.s')::uuid, 'one', 'text', 0),
  (current_setting('t.c2')::uuid, current_setting('t.s')::uuid, 'two', 'text', 1),
  (current_setting('t.nc')::uuid, current_setting('t.n')::uuid, 'other', 'text', 0);
INSERT INTO members (server_id, user_id, role) VALUES (current_setting('t.n')::uuid, current_setting('t.o')::uuid, 'owner');
INSERT INTO roles (id, server_id, name, permissions) VALUES
  (current_setting('t.g')::uuid, current_setting('t.s')::uuid, 'role g', 1048576),
  (current_setting('t.d')::uuid, current_setting('t.s')::uuid, 'role d', 1099511627776),
  (current_setting('t.p')::uuid, current_setting('t.s')::uuid, 'role p', 68719476736),
  (current_setting('t.r')::uuid, current_setting('t.s')::uuid, 'role r', 2);

-- cast_as: everything starts over, and A gets this standing: a base role, then
-- a letter for a role of the space. NULL leaves A outside, with what A wrote.
--   g "Manage Messages"   d "Administrator"   p "Publish Boards"   r "Manage Roles"
-- Polls of S: tp by T, tq by T and closed, ap by A. np is a poll of N. A and T
-- voted for the first answer of tp and tq. e is an event of S, ne one of N; A
-- said "going" to both.
CREATE FUNCTION pg_temp.cast_as(a text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE s uuid := current_setting('t.s')::uuid; o uuid := current_setting('t.o')::uuid;
  t uuid := current_setting('t.t')::uuid; me uuid := current_setting('t.a')::uuid;
BEGIN
  DELETE FROM polls WHERE channel_id IN (SELECT id FROM channels WHERE server_id IN (s, current_setting('t.n')::uuid));
  DELETE FROM events WHERE server_id IN (s, current_setting('t.n')::uuid);
  DELETE FROM members WHERE server_id = s;
  INSERT INTO members (server_id, user_id, role) VALUES (s, o, 'owner'), (s, t, 'member');
  IF a IS NOT NULL THEN
    INSERT INTO members (server_id, user_id, role) VALUES (s, me, split_part(a, ' ', 1));
    IF split_part(a, ' ', 2) <> '' THEN
      INSERT INTO user_roles (user_id, role_id) VALUES (me, current_setting('t.' || split_part(a, ' ', 2))::uuid);
    END IF;
  END IF;
  INSERT INTO polls (id, channel_id, question, created_by, closed_at) VALUES
    (current_setting('t.tp')::uuid, current_setting('t.c')::uuid, 'tp', t, NULL),
    (current_setting('t.tq')::uuid, current_setting('t.c')::uuid, 'tq', t, '2026-01-01'),
    (current_setting('t.ap')::uuid, current_setting('t.c')::uuid, 'ap', me, NULL),
    (current_setting('t.np')::uuid, current_setting('t.nc')::uuid, 'np', o, NULL);
  INSERT INTO poll_options (id, poll_id, text)
  SELECT current_setting('t.' || k)::uuid, current_setting('t.' || left(k, 2))::uuid, k
  FROM unnest(ARRAY['tp1', 'tp2', 'tq1', 'tq2', 'ap1', 'ap2', 'np1']) AS k;
  INSERT INTO poll_votes (poll_id, user_id, option_id)
  SELECT current_setting('t.' || k)::uuid, u, current_setting('t.' || k || '1')::uuid
  FROM unnest(ARRAY['tp', 'tq']) AS k, unnest(ARRAY[me, t]) AS u;
  INSERT INTO events (id, server_id, title, start_at, created_by) VALUES
    (current_setting('t.e')::uuid, s, 'e', now(), o), (current_setting('t.ne')::uuid, current_setting('t.n')::uuid, 'ne', now(), o);
  INSERT INTO event_rsvps (event_id, user_id, status) VALUES
    (current_setting('t.e')::uuid, me, 'going'), (current_setting('t.ne')::uuid, me, 'going');
END $$;

-- step: run a statement as o, a, t or anon and compare the outcome: the number
-- of rows, or the SQLSTATE of the refusal. Accepted changes stay until the next
-- cast_as. In stmt, {x} is the id of x.
CREATE FUNCTION pg_temp.fill(stmt text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE k text;
BEGIN
  FOREACH k IN ARRAY ARRAY['s', 'n', 'c', 'c2', 'nc', 'g', 'd', 'p', 'r', 'tp', 'tp1', 'tp2', 'tq', 'tq1', 'tq2',
    'ap', 'ap1', 'ap2', 'np', 'np1', 'e', 'ne', 'o', 'a', 't'] LOOP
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
-- vote, reply: the statements PostgREST makes of the app's upserts.
CREATE FUNCTION pg_temp.vote(name text, who text, poll text, answer text, want text) RETURNS void LANGUAGE sql AS $$
  SELECT pg_temp.step(name, who, format('INSERT INTO poll_votes (poll_id, user_id, option_id) VALUES ({%s}, {%s}, {%s})
    ON CONFLICT (poll_id, user_id) DO UPDATE SET poll_id = EXCLUDED.poll_id, user_id = EXCLUDED.user_id, option_id = EXCLUDED.option_id
    RETURNING *', poll, CASE who WHEN 'anon' THEN 'a' ELSE who END, answer), want);
$$;
CREATE FUNCTION pg_temp.reply(name text, who text, event text, answer text, want text) RETURNS void LANGUAGE sql AS $$
  SELECT pg_temp.step(name, who, format('INSERT INTO event_rsvps (event_id, user_id, status) VALUES ({%s}, {%s}, %L)
    ON CONFLICT (event_id, user_id) DO UPDATE SET event_id = EXCLUDED.event_id, user_id = EXCLUDED.user_id, status = EXCLUDED.status
    RETURNING *', event, CASE who WHEN 'anon' THEN 'a' ELSE who END, answer), want);
$$;
-- holds: a plain fact, read as postgres.
CREATE FUNCTION pg_temp.holds(name text, expr text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r boolean;
BEGIN
  EXECUTE 'SELECT (' || pg_temp.fill(expr) || ')' INTO r;
  INSERT INTO pg_temp.results VALUES (name, coalesce(r, false), r::text);
END $$;
\o /dev/null

-- ── Making polls ──────────────────────────────────────────────────────────────
SELECT pg_temp.cast_as('member');
SELECT pg_temp.step('a member makes a poll', 'a', $q$INSERT INTO polls (channel_id, question, created_by) VALUES ({c2}, 'q', {a}) RETURNING *$q$, '1');
SELECT pg_temp.step('a member adds the answers', 'a', $q$INSERT INTO poll_options (poll_id, text, position) SELECT id, x, 0 FROM polls, unnest(ARRAY['1', '2']) x WHERE channel_id = {c2} AND created_by = {a} RETURNING *$q$, '2');
SELECT pg_temp.step('a poll in the name of somebody else', 'a', $q$INSERT INTO polls (channel_id, question, created_by) VALUES ({c}, 'q', {t})$q$, '42501');
SELECT pg_temp.step('a poll in a space they are not in', 'a', $q$INSERT INTO polls (channel_id, question, created_by) VALUES ({nc}, 'q', {a})$q$, '42501');
SELECT pg_temp.step('a poll with a chosen date', 'a', $q$INSERT INTO polls (channel_id, question, created_by, created_at) VALUES ({c}, 'q', {a}, '2020-01-01')$q$, '42501');
SELECT pg_temp.step('a poll that starts closed', 'a', $q$INSERT INTO polls (channel_id, question, created_by, closed_at) VALUES ({c}, 'q', {a}, now())$q$, '42501');
SELECT pg_temp.step('an answer for the poll of somebody else', 'a', $q$INSERT INTO poll_options (poll_id, text, position) VALUES ({tp}, 'x', 9)$q$, '42501');
SELECT pg_temp.step('the author adds an answer to a closed poll', 't', $q$INSERT INTO poll_options (poll_id, text, position) VALUES ({tq}, 'x', 9)$q$, '42501');
SELECT pg_temp.step('the author changes an answer', 't', $q$UPDATE poll_options SET text = 'x' WHERE poll_id = {tp}$q$, '42501');
SELECT pg_temp.step('the author deletes an answer', 't', $q$DELETE FROM poll_options WHERE poll_id = {tp}$q$, '0');
SELECT pg_temp.cast_as('admin');
SELECT pg_temp.step('an admin adds an answer to the poll of somebody else', 'a', $q$INSERT INTO poll_options (poll_id, text, position) VALUES ({tp}, 'x', 9)$q$, '42501');
SELECT pg_temp.cast_as(NULL);
SELECT pg_temp.step('outside: makes a poll', 'a', $q$INSERT INTO polls (channel_id, question, created_by) VALUES ({c}, 'q', {a})$q$, '42501');
SELECT pg_temp.step('outside: adds an answer', 'a', $q$INSERT INTO poll_options (poll_id, text, position) VALUES ({tp}, 'x', 9)$q$, '42501');
SELECT pg_temp.step('outside: adds an answer to their own old poll', 'a', $q$INSERT INTO poll_options (poll_id, text, position) VALUES ({ap}, 'x', 9)$q$, '42501');
SELECT pg_temp.step('signed out: makes a poll', 'anon', $q$INSERT INTO polls (channel_id, question, created_by) VALUES ({c}, 'q', {a})$q$, '42501');
SELECT pg_temp.step('signed out: adds an answer', 'anon', $q$INSERT INTO poll_options (poll_id, text, position) VALUES ({tp}, 'x', 9)$q$, '42501');

-- ── Closing polls ─────────────────────────────────────────────────────────────
SELECT pg_temp.cast_as('member');
SELECT pg_temp.step('a member closes the poll of somebody else', 'a', $q$UPDATE polls SET closed_at = now() WHERE id = {tp}$q$, '0');
SELECT pg_temp.step('the author sets it to open', 'a', $q$UPDATE polls SET closed_at = NULL WHERE id = {ap}$q$, '42501');
SELECT pg_temp.step('the author closes their poll', 'a', $q$UPDATE polls SET closed_at = now() WHERE id = {ap} RETURNING *$q$, '1');
SELECT pg_temp.step('the author opens it again', 'a', $q$UPDATE polls SET closed_at = NULL WHERE id = {ap}$q$, '0');
SELECT pg_temp.step('the author changes the date of closing', 'a', $q$UPDATE polls SET closed_at = '2020-01-01' WHERE id = {ap}$q$, '0');
SELECT pg_temp.step('the author changes the question', 't', $q$UPDATE polls SET question = 'x' WHERE id = {tp}$q$, '42501');
SELECT pg_temp.step('the author moves a poll to another channel', 't', $q$UPDATE polls SET channel_id = {c2} WHERE id = {tp}$q$, '42501');
SELECT pg_temp.step('the author gives a poll away', 't', $q$UPDATE polls SET created_by = {a} WHERE id = {tp}$q$, '42501');
SELECT pg_temp.step('the author deletes a poll', 't', $q$DELETE FROM polls WHERE id = {tp}$q$, '0');
SELECT pg_temp.cast_as('moderator');
SELECT pg_temp.step('a moderator closes the poll of somebody else', 'a', $q$UPDATE polls SET closed_at = now() WHERE id = {tp} RETURNING *$q$, '1');
SELECT pg_temp.step('a moderator closes a poll of another space', 'a', $q$UPDATE polls SET closed_at = now() WHERE id = {np}$q$, '0');
SELECT pg_temp.step('a moderator changes the question', 'a', $q$UPDATE polls SET question = 'x' WHERE id = {ap}$q$, '42501');
SELECT pg_temp.cast_as('admin');
SELECT pg_temp.step('an admin closes the poll of somebody else', 'a', $q$UPDATE polls SET closed_at = now() WHERE id = {tp}$q$, '1');
SELECT pg_temp.step('the owner closes the poll of somebody else', 'o', $q$UPDATE polls SET closed_at = now() WHERE id = {ap}$q$, '1');
SELECT pg_temp.cast_as('member g');
SELECT pg_temp.step('Manage Messages closes the poll of somebody else', 'a', $q$UPDATE polls SET closed_at = now() WHERE id = {tp}$q$, '1');
SELECT pg_temp.cast_as('member d');
SELECT pg_temp.step('an administrator closes the poll of somebody else', 'a', $q$UPDATE polls SET closed_at = now() WHERE id = {tp}$q$, '1');
SELECT pg_temp.cast_as('member p');
SELECT pg_temp.step('another role closes the poll of somebody else', 'a', $q$UPDATE polls SET closed_at = now() WHERE id = {tp}$q$, '0');
SELECT pg_temp.cast_as(NULL);
SELECT pg_temp.step('outside: closes their own old poll', 'a', $q$UPDATE polls SET closed_at = now() WHERE id = {ap}$q$, '0');
SELECT pg_temp.step('signed out: closes a poll', 'anon', $q$UPDATE polls SET closed_at = now() WHERE id = {tp}$q$, '42501');

-- ── Voting ────────────────────────────────────────────────────────────────────
SELECT pg_temp.cast_as('member');
SELECT pg_temp.vote('a member votes', 'a', 'ap', 'ap1', '1');
SELECT pg_temp.vote('a member changes their vote', 'a', 'ap', 'ap2', '1');
SELECT pg_temp.holds('one vote is left, the new one', $q$(SELECT array_agg(option_id) = ARRAY[{ap2}::uuid] FROM poll_votes WHERE poll_id = {ap} AND user_id = {a})$q$);
SELECT pg_temp.vote('the owner votes', 'o', 'tp', 'tp2', '1');
SELECT pg_temp.vote('a first vote for an answer of another poll', 't', 'ap', 'tp1', '42501');
SELECT pg_temp.vote('a changed vote for an answer of another poll', 'a', 'ap', 'tp1', '42501');
SELECT pg_temp.vote('a first vote in a closed poll', 'o', 'tq', 'tq1', '42501');
SELECT pg_temp.vote('a changed vote in a closed poll', 'a', 'tq', 'tq2', '42501');
SELECT pg_temp.step('a changed vote in a closed poll, without the upsert', 'a', $q$UPDATE poll_votes SET option_id = {tq2} WHERE poll_id = {tq} AND user_id = {a}$q$, '0');
SELECT pg_temp.step('a vote leaves a closed poll', 't', $q$UPDATE poll_votes SET poll_id = {ap}, option_id = {ap1} WHERE poll_id = {tq} AND user_id = {t}$q$, '0');
SELECT pg_temp.step('a vote moves into a closed poll', 'o', $q$UPDATE poll_votes SET poll_id = {tq}, option_id = {tq1} WHERE poll_id = {tp} AND user_id = {o}$q$, '42501');
SELECT pg_temp.vote('a vote in a space they are not in', 'a', 'np', 'np1', '42501');
SELECT pg_temp.step('a vote in the name of somebody else', 'a', $q$INSERT INTO poll_votes (poll_id, user_id, option_id) VALUES ({ap}, {o}, {ap1})$q$, '42501');
SELECT pg_temp.step('the vote of somebody else', 'a', $q$UPDATE poll_votes SET option_id = {tp2} WHERE poll_id = {tp} AND user_id = {t}$q$, '0');
SELECT pg_temp.step('a vote turns into one of somebody else', 't', $q$UPDATE poll_votes SET user_id = {o} WHERE poll_id = {tp} AND user_id = {t}$q$, '42501');
SELECT pg_temp.cast_as(NULL);
SELECT pg_temp.vote('outside: votes', 'a', 'ap', 'ap1', '42501');
SELECT pg_temp.step('outside: votes, without the upsert', 'a', $q$INSERT INTO poll_votes (poll_id, user_id, option_id) VALUES ({ap}, {a}, {ap1})$q$, '42501');
SELECT pg_temp.vote('outside: changes an old vote', 'a', 'tp', 'tp2', '42501');
SELECT pg_temp.step('outside: changes an old vote, without the upsert', 'a', $q$UPDATE poll_votes SET option_id = {tp2} WHERE poll_id = {tp} AND user_id = {a}$q$, '0');
SELECT pg_temp.vote('signed out: votes', 'anon', 'tp', 'tp1', '42501');

-- ── Events ────────────────────────────────────────────────────────────────────
SELECT pg_temp.cast_as('moderator');
SELECT pg_temp.step('a moderator makes an event', 'a', $q$INSERT INTO events (server_id, channel_id, title, description, start_at, end_at, created_by) VALUES ({s}, NULL, 'x', '', now(), NULL, {a}) RETURNING *$q$, '1');
SELECT pg_temp.step('a moderator makes an event with a channel', 'a', $q$INSERT INTO events (server_id, channel_id, title, description, start_at, end_at, created_by) VALUES ({s}, {c}, 'x', '', now(), NULL, {a}) RETURNING *$q$, '1');
SELECT pg_temp.step('an event with a channel of another space', 'a', $q$INSERT INTO events (server_id, channel_id, title, start_at, created_by) VALUES ({s}, {nc}, 'x', now(), {a})$q$, '42501');
SELECT pg_temp.step('the owner of both, an event with a channel of the other space', 'o', $q$INSERT INTO events (server_id, channel_id, title, start_at, created_by) VALUES ({s}, {nc}, 'x', now(), {o})$q$, '42501');
SELECT pg_temp.step('an event in the name of somebody else', 'a', $q$INSERT INTO events (server_id, title, start_at, created_by) VALUES ({s}, 'x', now(), {o})$q$, '42501');
SELECT pg_temp.step('an event in a space they are not in', 'a', $q$INSERT INTO events (server_id, title, start_at, created_by) VALUES ({n}, 'x', now(), {a})$q$, '42501');
SELECT pg_temp.step('a moderator changes an event', 'a', $q$UPDATE events SET title = 'x' WHERE id = {e}$q$, '42501');
SELECT pg_temp.cast_as('member');
SELECT pg_temp.step('a member makes an event', 'a', $q$INSERT INTO events (server_id, title, start_at, created_by) VALUES ({s}, 'x', now(), {a})$q$, '42501');
SELECT pg_temp.cast_as('member g');
SELECT pg_temp.step('Manage Messages makes an event', 'a', $q$INSERT INTO events (server_id, title, start_at, created_by) VALUES ({s}, 'x', now(), {a})$q$, '1');
SELECT pg_temp.cast_as('member p');
SELECT pg_temp.step('another role makes an event', 'a', $q$INSERT INTO events (server_id, title, start_at, created_by) VALUES ({s}, 'x', now(), {a})$q$, '42501');
SELECT pg_temp.cast_as(NULL);
SELECT pg_temp.step('outside: makes an event', 'a', $q$INSERT INTO events (server_id, title, start_at, created_by) VALUES ({s}, 'x', now(), {a})$q$, '42501');
SELECT pg_temp.step('signed out: makes an event', 'anon', $q$INSERT INTO events (server_id, title, start_at, created_by) VALUES ({s}, 'x', now(), {a})$q$, '42501');

-- ── Replies to events ─────────────────────────────────────────────────────────
SELECT pg_temp.cast_as('member');
SELECT pg_temp.reply('a member replies', 't', 'e', 'maybe', '1');
SELECT pg_temp.reply('a member changes their reply', 't', 'e', 'not_going', '1');
SELECT pg_temp.holds('one reply is left, the new one', $q$(SELECT array_agg(status) = ARRAY['not_going'] FROM event_rsvps WHERE event_id = {e} AND user_id = {t})$q$);
SELECT pg_temp.reply('a reply in a space they are not in', 't', 'ne', 'going', '42501');
SELECT pg_temp.step('a reply moves to an event of another space', 't', $q$UPDATE event_rsvps SET event_id = {ne} WHERE event_id = {e} AND user_id = {t}$q$, '42501');
SELECT pg_temp.step('a reply in the name of somebody else', 'a', $q$INSERT INTO event_rsvps (event_id, user_id, status) VALUES ({e}, {o}, 'going')$q$, '42501');
SELECT pg_temp.step('the reply of somebody else', 't', $q$UPDATE event_rsvps SET status = 'maybe' WHERE event_id = {e} AND user_id = {a}$q$, '0');
SELECT pg_temp.step('a reply in a space they are not in, without the upsert', 't', $q$INSERT INTO event_rsvps (event_id, user_id, status) VALUES ({ne}, {t}, 'going')$q$, '42501');
SELECT pg_temp.cast_as(NULL);
SELECT pg_temp.reply('outside: replies', 'a', 'e', 'maybe', '42501');
SELECT pg_temp.step('outside: changes an old reply', 'a', $q$UPDATE event_rsvps SET status = 'maybe' WHERE event_id = {e} AND user_id = {a}$q$, '0');
SELECT pg_temp.reply('signed out: replies', 'anon', 'e', 'going', '42501');

-- ── Reading, as before ────────────────────────────────────────────────────────
SELECT pg_temp.cast_as('member');
SELECT pg_temp.step('a member reads the polls of the space', 'a', $q$SELECT 1 FROM polls WHERE id IN ({tp}, {tq}, {ap}, {np})$q$, '3');
SELECT pg_temp.step('a member reads answers and votes', 'a', $q$SELECT 1 FROM poll_options o JOIN poll_votes v ON v.option_id = o.id WHERE o.poll_id = {tp}$q$, '2');
SELECT pg_temp.step('a member reads the events of the space', 'a', $q$SELECT 1 FROM events WHERE id IN ({e}, {ne})$q$, '1');
SELECT pg_temp.cast_as(NULL);
SELECT pg_temp.step('outside: reads nothing', 'a', $q$SELECT 1 FROM polls WHERE id IN ({tp}, {ap}) UNION ALL SELECT 1 FROM events WHERE id = {e}$q$, '0');

-- ── Giving roles ──────────────────────────────────────────────────────────────
SELECT pg_temp.cast_as(NULL);
SELECT pg_temp.step('the owner gives a role to somebody outside', 'o', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({a}, {p})$q$, '42501');
SELECT pg_temp.step('the owner gives a role to a member', 'o', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {p}) RETURNING *$q$, '1');
SELECT pg_temp.step('the owner gives it twice', 'o', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {p})$q$, '23505');
SELECT pg_temp.step('the owner takes it back', 'o', $q$DELETE FROM user_roles WHERE user_id = {t} AND role_id = {p}$q$, '1');
SELECT pg_temp.cast_as('member r');
SELECT pg_temp.step('Manage Roles gives a role with more permissions', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {g})$q$, '42501');
SELECT pg_temp.step('Manage Roles gives their own role', 'a', $q$INSERT INTO user_roles (user_id, role_id) VALUES ({t}, {r})$q$, '1');

-- ── Grants ────────────────────────────────────────────────────────────────────
SELECT pg_temp.holds('signed-out visitors write none of these tables', $q$NOT EXISTS (
  SELECT 1 FROM unnest(ARRAY['polls', 'poll_options', 'poll_votes', 'events', 'event_rsvps']) t, unnest(ARRAY['INSERT', 'UPDATE']) p
  WHERE has_any_column_privilege('anon', t::regclass, p))$q$);
SELECT pg_temp.holds('of a poll, only the date of closing can be changed', $q$(SELECT array_agg(attname::text) = ARRAY['closed_at'] FROM pg_attribute WHERE attrelid = 'polls'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('authenticated', attrelid, attnum, 'UPDATE'))$q$);
SELECT pg_temp.holds('answers and events are not changed', $q$NOT has_any_column_privilege('authenticated', 'poll_options', 'UPDATE') AND NOT has_any_column_privilege('authenticated', 'events', 'UPDATE')$q$);
\o

SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name || (CASE WHEN ok THEN '' ELSE ' -> ' || coalesce(got, 'null') END) FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END)
FROM pg_temp.results;
ROLLBACK;
