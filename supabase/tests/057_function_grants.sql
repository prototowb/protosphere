-- Regression suite for migration 057 (function grants and search_path).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 057
-- twice (it is idempotent), checks each function's grants and settings, then
-- acts as real `anon` / `authenticated` users (forged request.jwt.claims) and
-- checks that the policies, RPCs and triggers that use these functions still
-- behave the same.
--
-- LOCAL STACK ONLY. Never run against a linked/hosted project.
--
--   docker cp supabase/migrations/057_function_grants.sql supabase_db_protocode-chat:/tmp/057.sql
--   docker cp supabase/tests/057_function_grants.sql      supabase_db_protocode-chat:/tmp/t057.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t057.sql
--
-- Every line of output should start with PASS. Requires a database at 056 or
-- 057 with one space owner (a member holding the space's administrator
-- role) whose space has a channel, and one other profile outside that space.
--
-- Historical suite: it does not run on a database at 058 or later, where the
-- RLS helpers live in schema private. supabase/tests/058_rls_helpers_private_schema.sql
-- covers the helpers from there.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;
\i /tmp/057.sql
\i /tmp/057.sql

-- ── Fixtures (as postgres) ──────────────────────────────────────────────────
-- A: owner/admin of space S (holds a role with the administrator bit there).
-- C: a channel of S. B: a profile outside S that is not the community owner.
SELECT NULL FROM (
  SELECT set_config('t.s', pick.s, true) AS s, set_config('t.a', pick.a, true) AS a
  FROM (
    SELECT m.server_id::text AS s, m.user_id::text AS a
    FROM members m
    JOIN user_roles ur ON ur.user_id = m.user_id
    JOIN roles r ON r.id = ur.role_id AND r.server_id = m.server_id
    WHERE m.role IN ('owner', 'admin')
      AND (r.permissions & 1099511627776) <> 0
      AND EXISTS (SELECT 1 FROM channels c WHERE c.server_id = m.server_id)
      AND NOT EXISTS (SELECT 1 FROM bans b WHERE b.server_id = m.server_id AND b.user_id = m.user_id)
    ORDER BY m.joined_at, m.server_id
    LIMIT 1
  ) AS pick
) AS chosen;
SELECT NULL FROM set_config('t.c', (SELECT id::text FROM channels
  WHERE server_id = current_setting('t.s', true)::uuid ORDER BY position, created_at, id LIMIT 1), true);
SELECT NULL FROM set_config('t.b', (SELECT p.id::text FROM profiles p
  WHERE p.id <> current_setting('t.a', true)::uuid
    AND NOT EXISTS (SELECT 1 FROM members m WHERE m.server_id = current_setting('t.s', true)::uuid AND m.user_id = p.id)
    AND NOT EXISTS (SELECT 1 FROM community_settings cs WHERE cs.owner_id = p.id)
  ORDER BY p.created_at, p.id LIMIT 1), true);
DO $$
BEGIN
  IF coalesce(current_setting('t.s', true), '') = '' OR coalesce(current_setting('t.c', true), '') = ''
     OR coalesce(current_setting('t.b', true), '') = '' THEN
    RAISE EXCEPTION 'fixtures: need a space owner with a channel and one profile outside that space';
  END IF;
END $$;
-- Fixed ids for rows this suite creates (all rolled back).
SELECT NULL FROM set_config('t.g', '00000000-0000-0000-0000-0000000057d1', true);  -- DM group
SELECT NULL FROM set_config('t.p', '00000000-0000-0000-0000-0000000057f1', true);  -- forum post
SELECT NULL FROM set_config('t.k', '00000000-0000-0000-0000-0000000057f2', true);  -- forum comment
SELECT NULL FROM set_config('t.n', '00000000-0000-0000-0000-0000000057a1', true);  -- new auth user
SELECT NULL FROM set_config('t.mp', (SELECT meta_points::text FROM profiles WHERE id = current_setting('t.a')::uuid), true);

CREATE FUNCTION pg_temp.act(uid text) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  SELECT set_config('request.jwt.claim.sub', uid, true);
$$;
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
-- expect_blocked: statement must raise 42501 or affect 0 rows.
CREATE FUNCTION pg_temp.expect_blocked(name text, stmt text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE n int;
BEGIN
  EXECUTE stmt; GET DIAGNOSTICS n = ROW_COUNT;
  INSERT INTO pg_temp.results VALUES (name, n = 0);
EXCEPTION WHEN insufficient_privilege THEN
  INSERT INTO pg_temp.results VALUES (name, true);
END $$;
-- expect_none: statement must succeed (no error at all) and affect 0 rows.
CREATE FUNCTION pg_temp.expect_none(name text, stmt text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE n int;
BEGIN
  EXECUTE stmt; GET DIAGNOSTICS n = ROW_COUNT;
  INSERT INTO pg_temp.results VALUES (name, n = 0);
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE '% failed: %', name, SQLERRM;
  INSERT INTO pg_temp.results VALUES (name, false);
END $$;
-- expect_ok: statement must succeed and affect >= 1 row.
CREATE FUNCTION pg_temp.expect_ok(name text, stmt text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE n int;
BEGIN
  EXECUTE stmt; GET DIAGNOSTICS n = ROW_COUNT;
  INSERT INTO pg_temp.results VALUES (name, n >= 1);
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
GRANT EXECUTE ON FUNCTION pg_temp.check(text, text), pg_temp.expect_blocked(text, text), pg_temp.expect_none(text, text),
  pg_temp.expect_ok(text, text), pg_temp.expect_error(text, text, text), pg_temp.act(text) TO authenticated, anon, service_role;

-- ── Grants and settings, per function ──────────────────────────────────────
-- anon / authenticated / service_role: may the role execute it?
-- public_grant: does PUBLIC keep an EXECUTE entry? row_sec: must row_security=off stay set?
CREATE TABLE pg_temp.expect (fn regprocedure, anon boolean, auth boolean, svc boolean, public_grant boolean,
  search_path text, row_sec boolean, secdef boolean);
INSERT INTO pg_temp.expect VALUES
  -- 1. trigger functions
  ('public.auto_join_dm_creator()',              false, false, true, false, 'public, pg_temp', false, true),
  ('public.auto_self_vote_on_comment()',         false, false, true, false, 'public, pg_temp', true,  true),
  ('public.bootstrap_first_user()',              false, false, true, false, 'public, pg_temp', true,  true),
  ('public.handle_new_user()',                   false, false, true, false, 'public, pg_temp', true,  true),
  ('public.subtract_meta_on_comment_delete()',   false, false, true, false, 'public, pg_temp', true,  true),
  ('public.subtract_meta_on_post_delete()',      false, false, true, false, 'public, pg_temp', true,  true),
  ('public.update_author_meta_points()',         false, false, true, false, 'public, pg_temp', true,  true),
  ('public.update_author_meta_points_comment()', false, false, true, false, 'public, pg_temp', true,  true),
  ('public.update_forum_comment_vote_score()',   false, false, true, false, 'public, pg_temp', true,  true),
  ('public.update_forum_post_vote_score()',      false, false, true, false, 'public, pg_temp', true,  true),
  ('public.set_forum_post_updated_at()',         false, false, true, false, '""',              false, false),
  -- 2. RLS helpers
  ('public.is_server_member(uuid, uuid)',              true,  true, true, true,  'public, pg_temp', false, true),
  ('public.has_role_or_above(uuid, uuid, text)',       true,  true, true, true,  'public, pg_temp', false, true),
  ('public.is_dm_member(uuid, uuid)',                  true,  true, true, true,  'public, pg_temp', false, true),
  ('public.user_has_permission(uuid, uuid, bigint)',   true,  true, true, true,  'public, pg_temp', false, true),
  ('public.is_registration_moderator(uuid)',           false, true, true, false, 'public, pg_temp', false, true),
  -- 3. RPCs
  ('public.use_community_invite(text)',                false, true, true, false, 'public, pg_temp', false, true),
  ('public.get_connectable_integrations(uuid)',        true,  true, true, true,  'public, pg_temp', true,  true),
  ('public.get_public_user_integrations(uuid)',        true,  true, true, false, 'public, pg_temp', false, true),
  ('public.cleanup_expired_messages()',                false, false, true, false, 'public, pg_temp', true,  true),
  -- 4. no caller
  ('public.get_member_role(uuid, uuid)',               false, false, true, false, 'public, pg_temp', false, true);

INSERT INTO pg_temp.results
SELECT format('grants %s: anon=%s authenticated=%s service_role=%s public=%s', e.fn, e.anon, e.auth, e.svc, e.public_grant),
       has_function_privilege('anon', e.fn, 'EXECUTE') = e.anon
   AND has_function_privilege('authenticated', e.fn, 'EXECUTE') = e.auth
   AND has_function_privilege('service_role', e.fn, 'EXECUTE') = e.svc
   AND EXISTS (SELECT 1 FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
               WHERE p.oid = e.fn AND a.grantee = 0 AND a.privilege_type = 'EXECUTE') = e.public_grant
FROM pg_temp.expect e;
INSERT INTO pg_temp.results
SELECT format('settings %s: search_path=%s%s', e.fn, e.search_path, CASE WHEN e.row_sec THEN ', row_security=off' ELSE '' END),
       ('search_path=' || e.search_path) = ANY (p.proconfig)
   AND ('row_security=off' = ANY (coalesce(p.proconfig, '{}'))) = e.row_sec
   AND p.prosecdef = e.secdef
FROM pg_temp.expect e JOIN pg_proc p ON p.oid = e.fn;

SELECT pg_temp.check('supabase_auth_admin may execute handle_new_user',
  $q$has_function_privilege('supabase_auth_admin', 'public.handle_new_user()', 'EXECUTE')$q$);
SELECT pg_temp.check('get_oauth_client_trust unchanged (authenticated only)', $q$
  has_function_privilege('authenticated', 'public.get_oauth_client_trust(text)', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.get_oauth_client_trust(text)', 'EXECUTE')$q$);
SELECT pg_temp.check('every public function pins search_path', $q$NOT EXISTS (
  SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prokind = 'f'
    AND NOT EXISTS (SELECT 1 FROM unnest(coalesce(p.proconfig, '{}')) c WHERE c LIKE 'search_path=%'))$q$);
SELECT pg_temp.check('anon executes no other SECURITY DEFINER function', $q$NOT EXISTS (
  SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef
    AND has_function_privilege('anon', p.oid, 'EXECUTE')
    AND p.oid NOT IN ('public.is_server_member(uuid, uuid)'::regprocedure, 'public.has_role_or_above(uuid, uuid, text)'::regprocedure,
                      'public.is_dm_member(uuid, uuid)'::regprocedure, 'public.user_has_permission(uuid, uuid, bigint)'::regprocedure,
                      'public.get_connectable_integrations(uuid)'::regprocedure, 'public.get_public_user_integrations(uuid)'::regprocedure))$q$);

-- ── New account: handle_new_user still creates the profile ──────────────────
SELECT pg_temp.expect_ok('new auth user inserted', format($q$
  INSERT INTO auth.users (id, instance_id, aud, role, email, raw_user_meta_data, raw_app_meta_data, created_at, updated_at)
  VALUES (%L, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 't057-new-user@example.test',
          '{"username":"t057_new_user","full_name":"T057 New User"}', '{}', now(), now())$q$, current_setting('t.n')));
SELECT pg_temp.check('new auth user gets a profile (handle_new_user)', format($q$EXISTS (
  SELECT 1 FROM profiles WHERE id = %L AND username = 't057_new_user' AND display_name = 'T057 New User')$q$, current_setting('t.n')));

-- ── anon: signed-out reads still work, policies still evaluate ─────────────
SET ROLE anon;
SELECT NULL FROM set_config('request.jwt.claims', '{"role":"anon"}', true);
SELECT NULL FROM set_config('request.jwt.claim.sub', '', true);
SELECT pg_temp.check('anon reads community settings (landing page)', $q$(SELECT count(*) >= 1 FROM community_settings)$q$);
SELECT pg_temp.check('anon channels read: empty, no error (is_server_member)', $q$(SELECT count(*) = 0 FROM channels)$q$);
SELECT pg_temp.check('anon members read: empty, no error (is_server_member)', $q$(SELECT count(*) = 0 FROM members)$q$);
SELECT pg_temp.check('anon messages read: empty, no error (is_server_member)', $q$(SELECT count(*) = 0 FROM messages)$q$);
SELECT pg_temp.check('anon DM members read: empty, no error (is_dm_member)', $q$(SELECT count(*) = 0 FROM direct_message_members)$q$);
SELECT pg_temp.check('anon automod read: empty, no error (user_has_permission)', $q$(SELECT count(*) = 0 FROM automod_rules)$q$);
SELECT pg_temp.expect_none('anon channel update: no rows, no error (has_role_or_above)',
  format($q$UPDATE channels SET name = name WHERE id = %L$q$, current_setting('t.c')));
SELECT pg_temp.check('anon get_connectable_integrations still callable', $q$(SELECT count(*) >= 0 FROM public.get_connectable_integrations(NULL))$q$);
SELECT pg_temp.check('anon get_public_user_integrations still callable',
  format($q$(SELECT count(*) >= 0 FROM public.get_public_user_integrations(%L))$q$, current_setting('t.a')));
SELECT pg_temp.expect_error('anon cannot call get_member_role', $q$SELECT public.get_member_role(NULL, NULL)$q$, '42501');
SELECT pg_temp.expect_error('anon cannot call cleanup_expired_messages', $q$SELECT public.cleanup_expired_messages()$q$, '42501');
SELECT pg_temp.expect_error('anon cannot call use_community_invite', $q$SELECT public.use_community_invite('t057-none')$q$, '42501');
SELECT pg_temp.expect_error('anon cannot call is_registration_moderator', $q$SELECT public.is_registration_moderator(NULL)$q$, '42501');
SELECT pg_temp.expect_error('anon cannot call a trigger function', $q$SELECT public.handle_new_user()$q$, '42501');

-- ── Member A: space reads and writes through the RLS helpers ───────────────
RESET ROLE;
SET ROLE authenticated;
SELECT pg_temp.act(current_setting('t.a'));
SELECT pg_temp.check('member reads the space''s channels (is_server_member)',
  format($q$(SELECT count(*) >= 1 FROM channels WHERE server_id = %L)$q$, current_setting('t.s')));
SELECT pg_temp.check('member reads the space''s members (is_server_member)',
  format($q$(SELECT count(*) >= 1 FROM members WHERE server_id = %L)$q$, current_setting('t.s')));
SELECT pg_temp.expect_ok('member posts a message (is_server_member)', format($q$
  INSERT INTO messages (channel_id, author_id, content) VALUES (%L, %L, 't057 message')$q$, current_setting('t.c'), current_setting('t.a')));
SELECT pg_temp.check('member reads the message', format($q$(SELECT count(*) = 1 FROM messages WHERE channel_id = %L AND content = 't057 message')$q$, current_setting('t.c')));
SELECT pg_temp.expect_ok('admin edits a channel (has_role_or_above)',
  format($q$UPDATE channels SET name = name WHERE id = %L$q$, current_setting('t.c')));
SELECT pg_temp.expect_ok('permission holder adds an automod rule (user_has_permission)', format($q$
  INSERT INTO automod_rules (server_id, name, rule_type) VALUES (%L, 't057 rule', 'word_filter')$q$, current_setting('t.s')));
SELECT pg_temp.check('permission-gated read (user_has_permission)',
  format($q$(SELECT count(*) = 1 FROM automod_rules WHERE server_id = %L AND name = 't057 rule')$q$, current_setting('t.s')));

-- DMs
SELECT pg_temp.expect_ok('member creates a DM group', format($q$INSERT INTO direct_message_groups (id) VALUES (%L)$q$, current_setting('t.g')));
SELECT pg_temp.check('creator joined by trigger (auto_join_dm_creator, is_dm_member)', format($q$(
  SELECT count(*) = 1 FROM direct_message_members WHERE dm_group_id = %L AND user_id = %L)$q$, current_setting('t.g'), current_setting('t.a')));
SELECT pg_temp.expect_ok('DM member adds B (is_dm_member)', format($q$
  INSERT INTO direct_message_members (dm_group_id, user_id) VALUES (%L, %L)$q$, current_setting('t.g'), current_setting('t.b')));
SELECT pg_temp.expect_ok('DM member sends a message', format($q$
  INSERT INTO direct_messages (dm_group_id, author_id, content) VALUES (%L, %L, 't057 dm')$q$, current_setting('t.g'), current_setting('t.a')));

-- RPCs the app calls signed in
SELECT pg_temp.check('get_connectable_integrations callable', $q$(SELECT count(*) >= 0 FROM public.get_connectable_integrations(NULL))$q$);
SELECT pg_temp.check('get_public_user_integrations callable',
  format($q$(SELECT count(*) >= 0 FROM public.get_public_user_integrations(%L))$q$, current_setting('t.a')));
SELECT pg_temp.expect_ok('member creates an invite', format($q$
  INSERT INTO community_invites (token, created_by, usage) VALUES ('t057-invite-token', %L, 'multi_use')$q$, current_setting('t.a')));
SELECT pg_temp.expect_ok('use_community_invite callable', $q$SELECT public.use_community_invite('t057-invite-token')$q$);
SELECT pg_temp.check('use_community_invite counted the use', $q$(SELECT use_count = 1 FROM community_invites WHERE token = 't057-invite-token')$q$);
SELECT pg_temp.check('is_registration_moderator callable', $q$public.is_registration_moderator(auth.uid())$q$);
SELECT pg_temp.expect_ok('moderator changes B''s account_status (policy + guard trigger)', format($q$
  UPDATE profiles SET account_status = CASE WHEN account_status = 'active' THEN 'pending' ELSE 'active' END WHERE id = %L$q$, current_setting('t.b')));
SELECT pg_temp.expect_error('authenticated cannot call get_member_role',
  format($q$SELECT public.get_member_role(%L, %L)$q$, current_setting('t.s'), current_setting('t.a')), '42501');
SELECT pg_temp.expect_error('authenticated cannot call cleanup_expired_messages', $q$SELECT public.cleanup_expired_messages()$q$, '42501');
SELECT pg_temp.expect_error('authenticated cannot call a trigger function', $q$SELECT public.update_forum_post_vote_score()$q$, '42501');

-- Forum: counters maintained by triggers that authenticated cannot execute
SELECT pg_temp.expect_ok('member creates a forum post', format($q$
  INSERT INTO forum_posts (id, space_id, type, title, created_by) VALUES (%L, %L, 'thread', 't057 post', %L)$q$,
  current_setting('t.p'), current_setting('t.s'), current_setting('t.a')));
SELECT pg_temp.expect_ok('member votes on the post', format($q$
  INSERT INTO forum_post_votes (post_id, user_id, value) VALUES (%L, %L, 1)$q$, current_setting('t.p'), current_setting('t.a')));
SELECT pg_temp.check('post vote_score after vote (update_forum_post_vote_score)',
  format($q$(SELECT vote_score = 1 FROM forum_posts WHERE id = %L)$q$, current_setting('t.p')));
SELECT pg_temp.check('author meta_points after post vote (update_author_meta_points)',
  format($q$(SELECT meta_points = %s + 1 FROM profiles WHERE id = %L)$q$, current_setting('t.mp'), current_setting('t.a')));
SELECT pg_temp.expect_ok('member comments on the post', format($q$
  INSERT INTO forum_comments (id, post_id, author_id, content) VALUES (%L, %L, %L, 't057 comment')$q$,
  current_setting('t.k'), current_setting('t.p'), current_setting('t.a')));
SELECT pg_temp.check('comment self-vote row (auto_self_vote_on_comment)', format($q$(
  SELECT count(*) = 1 FROM forum_comment_votes WHERE comment_id = %L AND user_id = %L AND value = 1)$q$, current_setting('t.k'), current_setting('t.a')));
SELECT pg_temp.check('comment vote_score after self-vote (update_forum_comment_vote_score)',
  format($q$(SELECT vote_score = 1 FROM forum_comments WHERE id = %L)$q$, current_setting('t.k')));
SELECT pg_temp.check('author meta_points after comment (update_author_meta_points_comment)',
  format($q$(SELECT meta_points = %s + 2 FROM profiles WHERE id = %L)$q$, current_setting('t.mp'), current_setting('t.a')));
SELECT pg_temp.expect_ok('member soft-deletes the comment', format($q$UPDATE forum_comments SET is_deleted = true WHERE id = %L$q$, current_setting('t.k')));
SELECT pg_temp.check('author meta_points after comment delete (subtract_meta_on_comment_delete)',
  format($q$(SELECT meta_points = %s + 1 FROM profiles WHERE id = %L)$q$, current_setting('t.mp'), current_setting('t.a')));
SELECT pg_temp.expect_ok('member edits the post', format($q$
  UPDATE forum_posts SET title = 't057 post edited', updated_at = '2000-01-01' WHERE id = %L$q$, current_setting('t.p')));
SELECT pg_temp.check('post updated_at set by trigger (set_forum_post_updated_at)',
  format($q$(SELECT updated_at > '2000-01-02' FROM forum_posts WHERE id = %L)$q$, current_setting('t.p')));
SELECT pg_temp.expect_ok('member soft-deletes the post', format($q$UPDATE forum_posts SET is_deleted = true WHERE id = %L$q$, current_setting('t.p')));
SELECT pg_temp.check('author meta_points after post delete (subtract_meta_on_post_delete)',
  format($q$(SELECT meta_points = %s FROM profiles WHERE id = %L)$q$, current_setting('t.mp'), current_setting('t.a')));
SELECT pg_temp.expect_ok('member changes the vote', format($q$
  UPDATE forum_post_votes SET value = -1 WHERE post_id = %L AND user_id = %L$q$, current_setting('t.p'), current_setting('t.a')));
SELECT pg_temp.check('post vote_score after vote change', format($q$(SELECT vote_score = -1 FROM forum_posts WHERE id = %L)$q$, current_setting('t.p')));
SELECT pg_temp.expect_ok('member removes the vote', format($q$
  DELETE FROM forum_post_votes WHERE post_id = %L AND user_id = %L$q$, current_setting('t.p'), current_setting('t.a')));
SELECT pg_temp.check('post vote_score after vote removal', format($q$(SELECT vote_score = 0 FROM forum_posts WHERE id = %L)$q$, current_setting('t.p')));

-- ── B: outside the space, inside the DM ────────────────────────────────────
SELECT pg_temp.act(current_setting('t.b'));
SELECT pg_temp.check('non-member sees no channels of the space',
  format($q$(SELECT count(*) = 0 FROM channels WHERE server_id = %L)$q$, current_setting('t.s')));
SELECT pg_temp.check('non-member sees no automod rules of the space',
  format($q$(SELECT count(*) = 0 FROM automod_rules WHERE server_id = %L)$q$, current_setting('t.s')));
SELECT pg_temp.expect_blocked('non-member cannot edit a channel',
  format($q$UPDATE channels SET name = name WHERE id = %L$q$, current_setting('t.c')));
SELECT pg_temp.check('DM member B reads the DM''s members (is_dm_member)',
  format($q$(SELECT count(*) = 2 FROM direct_message_members WHERE dm_group_id = %L)$q$, current_setting('t.g')));
SELECT pg_temp.check('DM member B reads the DM', format($q$(SELECT count(*) = 1 FROM direct_messages WHERE dm_group_id = %L)$q$, current_setting('t.g')));

-- ── service_role: keeps the functions that lost API access ─────────────────
RESET ROLE;
SET ROLE service_role;
SELECT pg_temp.check('service_role calls get_member_role',
  format($q$public.get_member_role(%L, %L) IN ('owner', 'admin')$q$, current_setting('t.s'), current_setting('t.a')));

RESET ROLE;
SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name FROM pg_temp.results;
ROLLBACK;
