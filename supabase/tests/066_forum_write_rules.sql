-- Regression suite for migration 066 (write rules of the forum).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 066
-- twice (it is idempotent), then writes to the forum as real `anon` /
-- `authenticated` users (forged request.jwt.claims).
--
-- Local stack:
--
--   docker cp supabase/migrations/066_forum_write_rules.sql supabase_db_protocode-chat:/tmp/066.sql
--   docker cp supabase/tests/066_forum_write_rules.sql      supabase_db_protocode-chat:/tmp/t066.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t066.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where 066 is already applied,
-- drop the two \i lines. Anywhere other than a local stack, run it only as a
-- rolled-back dry run.
--
-- Requires a database at 065 or later with at least two profiles.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

\i /tmp/066.sql
\i /tmp/066.sql

CREATE TABLE pg_temp.results (name text, ok boolean, got text);

-- ── Fixtures (as postgres, all rolled back) ────────────────────────────────
-- O owns the spaces H and F and wrote a post and a comment in each.
-- U is a member of H only, and has an older post and comment in F.
SELECT NULL FROM set_config('t.o', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id LIMIT 1), ''), true);
SELECT NULL FROM set_config('t.u', coalesce((SELECT id::text FROM profiles ORDER BY created_at, id OFFSET 1 LIMIT 1), ''), true);
DO $$
BEGIN
  IF current_setting('t.o') = '' OR current_setting('t.u') = '' THEN
    RAISE EXCEPTION 'fixtures: need two profiles';
  END IF;
END $$;
SELECT NULL FROM (VALUES ('h', 'a001'), ('f', 'a002'), ('ph', 'b001'), ('pf', 'b002'), ('pu', 'b003'),
  ('ch', 'c001'), ('cf', 'c002'), ('cu', 'c003')) AS v(k, n),
  LATERAL set_config('t.' || v.k, '00000000-0000-0000-0000-00000228' || v.n, true);
INSERT INTO servers (id, name, owner_id) VALUES
  (current_setting('t.h')::uuid, 'fixture-066 home', current_setting('t.o')::uuid),
  (current_setting('t.f')::uuid, 'fixture-066 other', current_setting('t.o')::uuid);
INSERT INTO members (server_id, user_id, role) VALUES
  (current_setting('t.h')::uuid, current_setting('t.o')::uuid, 'owner'),
  (current_setting('t.f')::uuid, current_setting('t.o')::uuid, 'owner'),
  (current_setting('t.h')::uuid, current_setting('t.u')::uuid, 'member');
INSERT INTO forum_posts (id, space_id, type, title, created_by) VALUES
  (current_setting('t.ph')::uuid, current_setting('t.h')::uuid, 'thread', 'ph', current_setting('t.o')::uuid),
  (current_setting('t.pf')::uuid, current_setting('t.f')::uuid, 'thread', 'pf', current_setting('t.o')::uuid),
  (current_setting('t.pu')::uuid, current_setting('t.f')::uuid, 'thread', 'pu', current_setting('t.u')::uuid);
INSERT INTO forum_comments (id, post_id, author_id, content) VALUES
  (current_setting('t.ch')::uuid, current_setting('t.ph')::uuid, current_setting('t.o')::uuid, 'ch'),
  (current_setting('t.cf')::uuid, current_setting('t.pf')::uuid, current_setting('t.o')::uuid, 'cf'),
  (current_setting('t.cu')::uuid, current_setting('t.pf')::uuid, current_setting('t.u')::uuid, 'cu');

-- step: run a statement as o, u or anon and compare the outcome: the number of
-- rows, or the SQLSTATE of the refusal. Accepted changes stay. In stmt, {h} {f}
-- are the spaces, {ph} {pf} {pu} the posts, {ch} {cf} {cu} the comments and
-- {o} {u} the users. Inserts leave out RETURNING on purpose: with it, the
-- rules for reading would refuse too.
CREATE FUNCTION pg_temp.fill(stmt text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE k text;
BEGIN
  FOREACH k IN ARRAY ARRAY['h', 'f', 'o', 'u', 'ph', 'pf', 'pu', 'ch', 'cf', 'cu'] LOOP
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

-- ── A member in their space: everything the app does ────────────────────────
SELECT pg_temp.step('writes a post', 'u', $q$INSERT INTO forum_posts (space_id, type, title, body, created_by, source_message_id) VALUES ({h}, 'thread', 'new', 'text', {u}, NULL) RETURNING *$q$, '1');
SELECT pg_temp.step('writes a page', 'u', $q$INSERT INTO forum_posts (space_id, type, title, created_by) VALUES ({h}, 'page', 'page', {u})$q$, '1');
SELECT pg_temp.step('edits the page', 'u', $q$UPDATE forum_posts SET content = '[]', title = 'page 2', updated_by = {u} WHERE title = 'page' RETURNING *$q$, '1');
SELECT pg_temp.step('deletes the page the way the app does', 'u', $q$UPDATE forum_posts SET is_deleted = true WHERE title = 'page 2'$q$, '1');
SELECT pg_temp.step('comments', 'u', $q$INSERT INTO forum_comments (post_id, author_id, content, parent_comment_id) VALUES ({ph}, {u}, 'mine', NULL) RETURNING *$q$, '1');
SELECT pg_temp.holds('a new comment has its author''s vote', $q$(SELECT vote_score = 1 FROM forum_comments WHERE content = 'mine')$q$);
SELECT pg_temp.step('answers a comment', 'u', $q$INSERT INTO forum_comments (post_id, author_id, content, parent_comment_id) VALUES ({ph}, {u}, 'answer', {ch})$q$, '1');
SELECT pg_temp.step('edits a comment', 'u', $q$UPDATE forum_comments SET content = 'mine 2', edited_at = now() WHERE content = 'mine' RETURNING *$q$, '1');
SELECT pg_temp.step('deletes a comment the way the app does', 'u', $q$UPDATE forum_comments SET is_deleted = true WHERE content = 'answer'$q$, '1');
SELECT pg_temp.step('votes on a post', 'u', $q$INSERT INTO forum_post_votes (post_id, user_id, value) VALUES ({ph}, {u}, 1)
  ON CONFLICT (post_id, user_id) DO UPDATE SET post_id = EXCLUDED.post_id, user_id = EXCLUDED.user_id, value = EXCLUDED.value RETURNING *$q$, '1');
SELECT pg_temp.step('changes the vote', 'u', $q$INSERT INTO forum_post_votes (post_id, user_id, value) VALUES ({ph}, {u}, -1)
  ON CONFLICT (post_id, user_id) DO UPDATE SET post_id = EXCLUDED.post_id, user_id = EXCLUDED.user_id, value = EXCLUDED.value RETURNING *$q$, '1');
SELECT pg_temp.holds('the post has the new score', $q$(SELECT vote_score = -1 FROM forum_posts WHERE id = {ph})$q$);
SELECT pg_temp.step('votes on a comment', 'u', $q$INSERT INTO forum_comment_votes (comment_id, user_id, value) VALUES ({ch}, {u}, 1)
  ON CONFLICT (comment_id, user_id) DO UPDATE SET comment_id = EXCLUDED.comment_id, user_id = EXCLUDED.user_id, value = EXCLUDED.value RETURNING *$q$, '1');
SELECT pg_temp.step('changes that vote', 'u', $q$INSERT INTO forum_comment_votes (comment_id, user_id, value) VALUES ({ch}, {u}, -1)
  ON CONFLICT (comment_id, user_id) DO UPDATE SET comment_id = EXCLUDED.comment_id, user_id = EXCLUDED.user_id, value = EXCLUDED.value RETURNING *$q$, '1');
SELECT pg_temp.holds('the comment has the new score', $q$(SELECT vote_score = 0 FROM forum_comments WHERE id = {ch})$q$);
SELECT pg_temp.step('reacts to a comment', 'u', $q$INSERT INTO forum_comment_reactions (comment_id, user_id, emoji) VALUES ({ch}, {u}, 'x') RETURNING *$q$, '1');

-- ── In a space without being a member ───────────────────────────────────────
SELECT pg_temp.step('writes a post elsewhere', 'u', $q$INSERT INTO forum_posts (space_id, type, title, created_by) VALUES ({f}, 'thread', 'no', {u})$q$, '42501');
SELECT pg_temp.step('comments elsewhere', 'u', $q$INSERT INTO forum_comments (post_id, author_id, content) VALUES ({pf}, {u}, 'no')$q$, '42501');
SELECT pg_temp.step('votes on a post elsewhere', 'u', $q$INSERT INTO forum_post_votes (post_id, user_id, value) VALUES ({pf}, {u}, 1)$q$, '42501');
SELECT pg_temp.step('votes on a comment elsewhere', 'u', $q$INSERT INTO forum_comment_votes (comment_id, user_id, value) VALUES ({cf}, {u}, 1)$q$, '42501');
SELECT pg_temp.step('reacts to a comment elsewhere', 'u', $q$INSERT INTO forum_comment_reactions (comment_id, user_id, emoji) VALUES ({cf}, {u}, 'x')$q$, '42501');
SELECT pg_temp.step('edits every post, theirs elsewhere included', 'u', $q$UPDATE forum_posts SET body = 'edited'$q$, '2');
SELECT pg_temp.holds('the older post elsewhere is unchanged', $q$(SELECT body IS NULL FROM forum_posts WHERE id = {pu})$q$);
SELECT pg_temp.step('edits every comment, theirs elsewhere included', 'u', $q$UPDATE forum_comments SET content = 'edited'$q$, '2');
SELECT pg_temp.holds('the older comment elsewhere is unchanged', $q$(SELECT content = 'cu' FROM forum_comments WHERE id = {cu})$q$);

-- ── Moving things there, or to another author ───────────────────────────────
SELECT pg_temp.step('moves posts', 'u', $q$UPDATE forum_posts SET space_id = {f}$q$, '42501');
SELECT pg_temp.step('moves comments', 'u', $q$UPDATE forum_comments SET post_id = {pf}$q$, '42501');
SELECT pg_temp.step('moves a vote on a post', 'u', $q$UPDATE forum_post_votes SET post_id = {pf} WHERE post_id = {ph}$q$, '42501');
SELECT pg_temp.step('moves a vote on a comment', 'u', $q$UPDATE forum_comment_votes SET comment_id = {cf} WHERE comment_id = {ch}$q$, '42501');
SELECT pg_temp.step('writes ' || c || ' of a post', 'u', format('UPDATE forum_posts SET %s WHERE created_by = {u}', c), '42501')
FROM unnest(ARRAY['created_by = {o}', 'marked_by = {u}', 'vote_score = 99', 'created_at = now()']) c;
SELECT pg_temp.step('writes ' || c || ' of a comment', 'u', format('UPDATE forum_comments SET %s WHERE author_id = {u}', c), '42501')
FROM unnest(ARRAY['author_id = {o}', 'vote_score = 99', 'created_at = now()']) c;
SELECT pg_temp.step('writes a post with a score', 'u', $q$INSERT INTO forum_posts (space_id, type, title, created_by, vote_score) VALUES ({h}, 'thread', 'no', {u}, 99)$q$, '42501');
SELECT pg_temp.step('writes a comment with a score', 'u', $q$INSERT INTO forum_comments (post_id, author_id, content, vote_score) VALUES ({ph}, {u}, 'no', 99)$q$, '42501');
SELECT pg_temp.step('writes a post for somebody else', 'u', $q$INSERT INTO forum_posts (space_id, type, title, created_by) VALUES ({h}, 'thread', 'no', {o})$q$, '42501');
SELECT pg_temp.step('comments for somebody else', 'u', $q$INSERT INTO forum_comments (post_id, author_id, content) VALUES ({ph}, {o}, 'no')$q$, '42501');
SELECT pg_temp.step('votes for somebody else', 'u', $q$INSERT INTO forum_post_votes (post_id, user_id, value) VALUES ({ph}, {o}, 1)$q$, '42501');
SELECT pg_temp.step('edits somebody else''s post', 'u', $q$UPDATE forum_posts SET title = 'no' WHERE id = {ph}$q$, '0');
SELECT pg_temp.step('edits somebody else''s comment', 'u', $q$UPDATE forum_comments SET content = 'no' WHERE id = {ch}$q$, '0');

-- ── The other space's member, and signed out ────────────────────────────────
SELECT pg_temp.step('writes in the other space', 'o', $q$INSERT INTO forum_posts (space_id, type, title, created_by) VALUES ({f}, 'thread', 'fine', {o})$q$, '1');
SELECT pg_temp.step('writes a post', 'anon', $q$INSERT INTO forum_posts (space_id, type, title, created_by) VALUES ({h}, 'thread', 'no', {u})$q$, '42501');
SELECT pg_temp.step('comments', 'anon', $q$INSERT INTO forum_comments (post_id, author_id, content) VALUES ({ph}, {u}, 'no')$q$, '42501');
SELECT pg_temp.step('votes', 'anon', $q$INSERT INTO forum_post_votes (post_id, user_id, value) VALUES ({ph}, {o}, 1)$q$, '42501');
SELECT pg_temp.step('edits posts', 'anon', $q$UPDATE forum_posts SET title = 'no'$q$, '42501');
SELECT pg_temp.holds('nothing refused has left a trace', $q$(SELECT count(*) = 0 FROM forum_posts WHERE title = 'no')
  AND (SELECT count(*) = 0 FROM forum_comments WHERE content = 'no')
  AND (SELECT vote_score = 0 FROM forum_posts WHERE id = {pf})
  AND (SELECT vote_score = 1 FROM forum_comments WHERE id = {cf})$q$);
\o

SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name || (CASE WHEN ok THEN '' ELSE ' -> ' || coalesce(got, 'null') END) FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END)
FROM pg_temp.results;
ROLLBACK;
