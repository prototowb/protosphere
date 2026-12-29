-- Regression suite for migration 058 (RLS helper functions move to schema
-- private).
--
-- Runs entirely inside a transaction that ends in ROLLBACK: it applies 058
-- twice (it is idempotent), checks where the helpers live, their settings and
-- grants, and that guard_profile_update changed only the helper's schema. It
-- then acts as real `anon` / `authenticated` / `service_role` users (forged
-- request.jwt.claims) and checks that every policy family that calls a helper
-- still behaves the same, including Realtime's per-subscriber check. It ends
-- with three controls that show the grants and the schema qualification are
-- load-bearing.
--
-- Local stack:
--
--   docker cp supabase/migrations/058_rls_helpers_private_schema.sql supabase_db_protocode-chat:/tmp/058.sql
--   docker cp supabase/tests/058_rls_helpers_private_schema.sql      supabase_db_protocode-chat:/tmp/t058.sql
--   MSYS_NO_PATHCONV=1 docker exec supabase_db_protocode-chat psql -U postgres -d postgres -tA -f /tmp/t058.sql
--
-- Every result line should start with PASS; the last line is
-- `SUMMARY <passed>/<total> PASS`. On a database where 058 is already applied,
-- drop the two \i lines. Anywhere other than a local stack, run it only as a
-- rolled-back dry run. Not transactional: realtime.subscription_id_seq
-- advances by four.
--
-- Requires a database at 057 (or at 058 without the \i lines) with one space
-- owner (a member holding the space's administrator role) whose space has a
-- channel, and one other profile outside that space that is neither the
-- community owner nor a registration moderator.

\set ON_ERROR_STOP on
\set QUIET on
BEGIN;

-- ── Before 058: what must not change ───────────────────────────────────────
SELECT NULL FROM set_config('t.guard_src0', (SELECT replace(prosrc, E'\r', '') FROM pg_proc
  WHERE oid = 'public.guard_profile_update()'::regprocedure), true);
SELECT NULL FROM set_config('t.guard_acl0', (SELECT coalesce(proacl::text, 'NULL') FROM pg_proc
  WHERE oid = 'public.guard_profile_update()'::regprocedure), true);
CREATE TEMP TABLE helper0 AS
  SELECT p.proname || '(' || oidvectortypes(p.proargtypes) || ')' AS sig,
         coalesce(p.proacl::text, 'NULL') AS acl, md5(p.prosrc) AS src
  FROM pg_proc p
  WHERE p.proname IN ('is_server_member', 'has_role_or_above', 'is_dm_member', 'user_has_permission', 'is_registration_moderator');

\i /tmp/058.sql
\i /tmp/058.sql

-- ── Fixtures (as postgres) ──────────────────────────────────────────────────
-- A: owner/admin of space S (holds a role with the administrator bit there).
-- C: a channel of S. R: a role of S. B: a profile outside S that is neither
-- the community owner nor a registration moderator.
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
SELECT NULL FROM set_config('t.r', (SELECT id::text FROM roles
  WHERE server_id = current_setting('t.s', true)::uuid ORDER BY position, id LIMIT 1), true);
-- Since 064 only the community owner handles registrations, so A is that too.
UPDATE community_settings SET owner_id = current_setting('t.a', true)::uuid;
SELECT NULL FROM set_config('t.b', (SELECT p.id::text FROM profiles p
  WHERE p.id <> current_setting('t.a', true)::uuid
    AND NOT EXISTS (SELECT 1 FROM members m WHERE m.server_id = current_setting('t.s', true)::uuid AND m.user_id = p.id)
    AND NOT EXISTS (SELECT 1 FROM community_settings cs WHERE cs.owner_id = p.id)
    AND NOT private.is_registration_moderator(p.id)
  ORDER BY p.created_at, p.id LIMIT 1), true);
DO $$
BEGIN
  IF coalesce(current_setting('t.s', true), '') = '' OR coalesce(current_setting('t.c', true), '') = ''
     OR coalesce(current_setting('t.r', true), '') = '' OR coalesce(current_setting('t.b', true), '') = '' THEN
    RAISE EXCEPTION 'fixtures: need a space owner with a channel and one profile outside that space';
  END IF;
END $$;
-- Fixed ids for rows this suite creates (all rolled back).
SELECT NULL FROM set_config('t.g',  '00000000-0000-0000-0000-0000000218d1', true);  -- DM group
SELECT NULL FROM set_config('t.m',  '00000000-0000-0000-0000-0000000218a1', true);  -- A's message
SELECT NULL FROM set_config('t.m2', '00000000-0000-0000-0000-0000000218a2', true);  -- A's DM
SELECT NULL FROM set_config('t.m3', '00000000-0000-0000-0000-0000000218a3', true);  -- B's message in C
SELECT NULL FROM set_config('t.at', '00000000-0000-0000-0000-0000000218b1', true);  -- attachment on it
SELECT NULL FROM set_config('t.ro', '00000000-0000-0000-0000-0000000218f1', true);  -- new role in S
SELECT NULL FROM set_config('t.n',  '00000000-0000-0000-0000-0000000218c1', true);  -- outsider (no profile)

-- Rows A needs to read or moderate.
INSERT INTO audit_log (server_id, actor_id, action, target_type, target_id)
  VALUES (current_setting('t.s')::uuid, current_setting('t.a')::uuid, 't218', 'channel', 'x');
INSERT INTO reports (reporter_id, reported_type, reported_id, server_id, category)
  VALUES (current_setting('t.a')::uuid, 'user', 'x', current_setting('t.s')::uuid, 'other');
INSERT INTO messages (id, channel_id, author_id, content)
  VALUES (current_setting('t.m3')::uuid, current_setting('t.c')::uuid, current_setting('t.b')::uuid, 't218 message by B');
INSERT INTO message_attachments (id, message_id, storage_path, file_name, file_size, mime_type)
  VALUES (current_setting('t.at')::uuid, current_setting('t.m3')::uuid, 't218/x.txt', 'x.txt', 1, 'text/plain');
DELETE FROM channel_role_overrides WHERE channel_id = current_setting('t.c')::uuid AND role_id = current_setting('t.r')::uuid;
DELETE FROM mutes WHERE server_id = current_setting('t.s')::uuid AND user_id = current_setting('t.b')::uuid;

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
GRANT EXECUTE ON FUNCTION pg_temp.check(text, text), pg_temp.expect_none(text, text), pg_temp.expect_ok(text, text),
  pg_temp.expect_error(text, text, text), pg_temp.act(text) TO authenticated, anon, service_role;

-- ── Catalog: the helpers ────────────────────────────────────────────────────
-- anon / authenticated / service_role: may the role execute it?
-- public_grant: does PUBLIC keep an EXECUTE entry?
CREATE TABLE pg_temp.expect (sig text, anon boolean, auth boolean, svc boolean, public_grant boolean);
INSERT INTO pg_temp.expect VALUES
  ('is_server_member(uuid, uuid)',              true,  true, true, true),
  ('has_role_or_above(uuid, uuid, text)',       true,  true, true, true),
  ('is_dm_member(uuid, uuid)',                  true,  true, true, true),
  ('user_has_permission(uuid, uuid, bigint)',   true,  true, true, true),
  ('is_registration_moderator(uuid)',           false, true, true, false);

INSERT INTO pg_temp.results
SELECT format('helper %s: in private only; SECURITY DEFINER, STABLE, search_path=public, pg_temp, owner postgres', e.sig),
       to_regprocedure('private.' || e.sig) IS NOT NULL
   AND to_regprocedure('public.' || e.sig) IS NULL
   AND p.prosecdef AND p.provolatile = 's' AND p.proconfig = '{"search_path=public, pg_temp"}'
   AND p.proowner = 'postgres'::regrole
FROM pg_temp.expect e LEFT JOIN pg_proc p ON p.oid = to_regprocedure('private.' || e.sig);
INSERT INTO pg_temp.results
SELECT format('helper %s: grants anon=%s authenticated=%s service_role=%s public=%s', e.sig, e.anon, e.auth, e.svc, e.public_grant),
       has_function_privilege('anon', p.oid, 'EXECUTE') = e.anon
   AND has_function_privilege('authenticated', p.oid, 'EXECUTE') = e.auth
   AND has_function_privilege('service_role', p.oid, 'EXECUTE') = e.svc
   AND EXISTS (SELECT 1 FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
               WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE') = e.public_grant
FROM pg_temp.expect e LEFT JOIN pg_proc p ON p.oid = to_regprocedure('private.' || e.sig);
INSERT INTO pg_temp.results
SELECT format('helper %s: grants and body exactly as before the migration', e.sig),
       coalesce(p.proacl::text, 'NULL') = h.acl AND md5(p.prosrc) = h.src
FROM pg_temp.expect e
LEFT JOIN pg_proc p ON p.oid = to_regprocedure('private.' || e.sig)
LEFT JOIN pg_temp.helper0 h ON h.sig = e.sig;
SELECT pg_temp.check('no function of these names outside private', $q$NOT EXISTS (SELECT 1 FROM pg_proc
  WHERE proname IN ('is_server_member', 'has_role_or_above', 'is_dm_member', 'user_has_permission', 'is_registration_moderator')
    AND pronamespace <> 'private'::regnamespace)$q$);

-- ── Catalog: schema private ─────────────────────────────────────────────────
SELECT pg_temp.check('schema private: owner postgres; USAGE anon=f authenticated=t service_role=t; no CREATE; no PUBLIC entry', $q$
  (SELECT nspowner = 'postgres'::regrole FROM pg_namespace WHERE nspname = 'private')
  AND NOT has_schema_privilege('anon', 'private', 'USAGE')
  AND has_schema_privilege('authenticated', 'private', 'USAGE')
  AND has_schema_privilege('service_role', 'private', 'USAGE')
  AND NOT has_schema_privilege('anon', 'private', 'CREATE')
  AND NOT has_schema_privilege('authenticated', 'private', 'CREATE')
  AND NOT EXISTS (SELECT 1 FROM pg_namespace n, aclexplode(n.nspacl) a WHERE n.nspname = 'private' AND a.grantee = 0)$q$);

-- ── Catalog: policies and other dependents ──────────────────────────────────
CREATE TABLE pg_temp.expected_policies (tbl text, pol text);
INSERT INTO pg_temp.expected_policies VALUES
  ('audit_log', 'audit_log_select'),
  ('automod_rules', 'automod_rules_delete'), ('automod_rules', 'automod_rules_insert'),
  ('automod_rules', 'automod_rules_select'), ('automod_rules', 'automod_rules_update'),
  ('bans', 'bans_delete'), ('bans', 'bans_insert'), ('bans', 'bans_select'),
  ('channel_categories', 'channel_categories_delete'), ('channel_categories', 'channel_categories_insert'),
  ('channel_categories', 'channel_categories_select'), ('channel_categories', 'channel_categories_update'),
  ('channel_role_overrides', 'channel_overrides_delete'), ('channel_role_overrides', 'channel_overrides_insert'),
  ('channel_role_overrides', 'channel_overrides_update'),
  ('channels', 'channels_delete'), ('channels', 'channels_insert'), ('channels', 'channels_select'), ('channels', 'channels_update'),
  ('direct_message_members', 'dm_members_insert'), ('direct_message_members', 'dm_members_select'),
  ('direct_messages', 'dm_messages_update'),
  ('members', 'members_delete'), ('members', 'members_select'), ('members', 'members_update'),
  ('message_attachments', 'attachments_member_select'),
  ('messages', 'messages_delete'), ('messages', 'messages_insert'), ('messages', 'messages_pin_by_moderator'), ('messages', 'messages_select'),
  ('mutes', 'mutes_delete'), ('mutes', 'mutes_insert'), ('mutes', 'mutes_update'),
  ('profiles', 'registration moderators can update account_status'),
  ('reactions', 'reactions_insert'), ('reactions', 'reactions_select'),
  ('reports', 'reports_select_mod'), ('reports', 'reports_update'),
  ('roles', 'roles_delete'), ('roles', 'roles_insert'), ('roles', 'roles_update'),
  ('servers', 'servers_update'),
  ('user_roles', 'user_roles_delete'), ('user_roles', 'user_roles_insert');
CREATE VIEW pg_temp.actual_policies AS
  SELECT DISTINCT pn.nspname::text || '.' || pc.relname::text AS tbl, po.polname::text AS pol
  FROM pg_depend d
  JOIN pg_policy po ON po.oid = d.objid
  JOIN pg_class pc ON pc.oid = po.polrelid
  JOIN pg_namespace pn ON pn.oid = pc.relnamespace
  JOIN pg_proc f ON f.oid = d.refobjid
  WHERE d.classid = 'pg_policy'::regclass AND d.refclassid = 'pg_proc'::regclass AND f.pronamespace = 'private'::regnamespace
    AND f.proname IN ('is_server_member', 'has_role_or_above', 'is_dm_member', 'user_has_permission', 'is_registration_moderator')
    AND pc.relname <> 'boards' AND pc.relname NOT LIKE 'forum%' AND po.polname NOT IN ('servers_select', 'space_invite_codes_select');  -- 065, 066 and 068, newer than this suite
SELECT pg_temp.check('the 44 expected policies call the five helpers, no more, no fewer', $q$
  NOT EXISTS (SELECT 'public.' || tbl, pol FROM pg_temp.expected_policies EXCEPT SELECT tbl, pol FROM pg_temp.actual_policies)
  AND NOT EXISTS (SELECT tbl, pol FROM pg_temp.actual_policies EXCEPT SELECT 'public.' || tbl, pol FROM pg_temp.expected_policies)
  AND (SELECT count(*) FROM pg_temp.actual_policies) = 44$q$);
SELECT pg_temp.check('46 policy -> helper dependencies', $q$(SELECT count(*) FROM pg_depend d JOIN pg_proc f ON f.oid = d.refobjid
  JOIN pg_policy po ON po.oid = d.objid JOIN pg_class pc ON pc.oid = po.polrelid AND pc.relname <> 'boards' AND pc.relname NOT LIKE 'forum%' AND po.polname NOT IN ('servers_select', 'space_invite_codes_select')
  WHERE d.classid = 'pg_policy'::regclass AND d.refclassid = 'pg_proc'::regclass AND f.pronamespace = 'private'::regnamespace
    AND f.proname IN ('is_server_member', 'has_role_or_above', 'is_dm_member', 'user_has_permission', 'is_registration_moderator')) = 46$q$);
SELECT pg_temp.check('nothing but policies depends on the helpers', $q$NOT EXISTS (SELECT 1 FROM pg_depend d JOIN pg_proc f ON f.oid = d.refobjid
  WHERE d.refclassid = 'pg_proc'::regclass AND f.pronamespace = 'private'::regnamespace AND d.classid <> 'pg_policy'::regclass
    AND f.proname IN ('is_server_member', 'has_role_or_above', 'is_dm_member', 'user_has_permission', 'is_registration_moderator'))$q$);
SELECT pg_temp.check('policies display the helpers as private.*', $q$NOT EXISTS (SELECT 1 FROM pg_policies
  WHERE coalesce(qual, '') || ' ' || coalesce(with_check, '')
        ~ '(^|[^.])\m(is_server_member|has_role_or_above|is_dm_member|user_has_permission|is_registration_moderator)\(')$q$);
SELECT pg_temp.check('no function body outside private names a helper, except guard_profile_update, discuss_board (065) and regenerate_space_invite (068)', $q$NOT EXISTS (
  SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname NOT IN ('pg_catalog', 'information_schema', 'private')
    AND p.prosrc ~ '(is_server_member|has_role_or_above|is_dm_member|user_has_permission|is_registration_moderator)'
    AND p.oid <> 'public.guard_profile_update()'::regprocedure
    AND p.oid IS DISTINCT FROM to_regprocedure('public.discuss_board(uuid,text)')
    AND p.oid IS DISTINCT FROM to_regprocedure('public.regenerate_space_invite(uuid)'))$q$);

-- ── Catalog: guard_profile_update ───────────────────────────────────────────
-- The md5 is that of 055's body (as deployed) with only the helper's schema
-- changed, line endings normalised to LF.
SELECT pg_temp.check('guard_profile_update: body is 055''s except private.is_registration_moderator', $q$
  (SELECT md5(replace(prosrc, E'\r', '')) = '0627a93b36da305ea0458260f4f785fb'
          AND replace(prosrc, E'\r', '') = replace(current_setting('t.guard_src0'), 'public.is_registration_moderator', 'private.is_registration_moderator')
          AND (SELECT count(*) FROM regexp_matches(prosrc, 'is_registration_moderator', 'g')) = 1
          AND prosrc ~ 'IF NOT private\.is_registration_moderator\(auth\.uid\(\)\) THEN'
   FROM pg_proc WHERE oid = 'public.guard_profile_update()'::regprocedure)$q$);
SELECT pg_temp.check('guard_profile_update: invoker, plpgsql, search_path=public, owner and grants unchanged, trigger enabled', $q$
  (SELECT NOT p.prosecdef AND p.proconfig = '{search_path=public}' AND l.lanname = 'plpgsql' AND p.provolatile = 'v'
          AND p.proowner = 'postgres'::regrole AND coalesce(p.proacl::text, 'NULL') = current_setting('t.guard_acl0')
   FROM pg_proc p JOIN pg_language l ON l.oid = p.prolang WHERE p.oid = 'public.guard_profile_update()'::regprocedure)
  AND EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'guard_profile_update' AND tgrelid = 'public.profiles'::regclass
              AND tgfoid = 'public.guard_profile_update()'::regprocedure AND tgenabled = 'O')$q$);

-- ── Catalog: 057's sweep, updated ───────────────────────────────────────────
SELECT pg_temp.check('anon executes no SECURITY DEFINER function in public but the two integration RPCs', $q$NOT EXISTS (
  SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef
    AND has_function_privilege('anon', p.oid, 'EXECUTE')
    AND p.oid NOT IN ('public.get_connectable_integrations(uuid)'::regprocedure, 'public.get_public_user_integrations(uuid)'::regprocedure))$q$);
SELECT pg_temp.check('every public function pins search_path', $q$NOT EXISTS (
  SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prokind = 'f'
    AND NOT EXISTS (SELECT 1 FROM unnest(coalesce(p.proconfig, '{}')) c WHERE c LIKE 'search_path=%'))$q$);

-- ── anon ────────────────────────────────────────────────────────────────────
SET ROLE anon;
SELECT NULL FROM set_config('request.jwt.claims', '{"role":"anon"}', true);
SELECT NULL FROM set_config('request.jwt.claim.sub', '', true);
SELECT pg_temp.expect_error('anon: public.is_server_member does not exist (42883)',
  format($q$SELECT public.is_server_member(%L, %L)$q$, current_setting('t.s'), current_setting('t.a')), '42883');
SELECT pg_temp.expect_error('anon: public.has_role_or_above does not exist (42883)',
  format($q$SELECT public.has_role_or_above(%L, %L, 'admin')$q$, current_setting('t.s'), current_setting('t.a')), '42883');
SELECT pg_temp.expect_error('anon: public.is_dm_member does not exist (42883)', $q$SELECT public.is_dm_member(NULL::uuid, NULL::uuid)$q$, '42883');
SELECT pg_temp.expect_error('anon: public.user_has_permission does not exist (42883)',
  format($q$SELECT public.user_has_permission(%L, %L, 8)$q$, current_setting('t.s'), current_setting('t.a')), '42883');
SELECT pg_temp.expect_error('anon: public.is_registration_moderator does not exist (42883)',
  $q$SELECT public.is_registration_moderator(NULL::uuid)$q$, '42883');
SELECT pg_temp.expect_error('anon: private.is_server_member denied (42501, no USAGE)',
  format($q$SELECT private.is_server_member(%L, %L)$q$, current_setting('t.s'), current_setting('t.a')), '42501');
SELECT pg_temp.expect_error('anon: private.has_role_or_above denied (42501, no USAGE)',
  format($q$SELECT private.has_role_or_above(%L, %L, 'admin')$q$, current_setting('t.s'), current_setting('t.a')), '42501');
SELECT pg_temp.expect_error('anon: private.is_dm_member denied (42501, no USAGE)', $q$SELECT private.is_dm_member(NULL::uuid, NULL::uuid)$q$, '42501');
SELECT pg_temp.expect_error('anon: private.user_has_permission denied (42501, no USAGE)',
  format($q$SELECT private.user_has_permission(%L, %L, 8)$q$, current_setting('t.s'), current_setting('t.a')), '42501');
SELECT pg_temp.expect_error('anon: private.is_registration_moderator denied (42501)',
  $q$SELECT private.is_registration_moderator(NULL::uuid)$q$, '42501');
SELECT pg_temp.check('anon reads community settings (landing page)', $q$(SELECT count(*) >= 1 FROM community_settings)$q$);
SELECT pg_temp.check('anon reads of helper-gated tables: empty, no error', $q$
  (SELECT count(*) FROM channels) + (SELECT count(*) FROM members) + (SELECT count(*) FROM messages) + (SELECT count(*) FROM bans)
  + (SELECT count(*) FROM channel_categories) + (SELECT count(*) FROM reactions) + (SELECT count(*) FROM message_attachments)
  + (SELECT count(*) FROM direct_message_members) + (SELECT count(*) FROM automod_rules)
  + (SELECT count(*) FROM audit_log WHERE server_id IS NOT NULL) + (SELECT count(*) FROM reports WHERE server_id IS NOT NULL)
  + (SELECT count(*) FROM mutes) + (SELECT count(*) FROM channel_role_overrides) = 0$q$);
SELECT pg_temp.expect_none('anon channel update: no rows, no error',
  format($q$UPDATE channels SET name = name WHERE id = %L$q$, current_setting('t.c')));

-- ── A: member, admin, permission holder, registration moderator ────────────
RESET ROLE;
SET ROLE authenticated;
SELECT pg_temp.act(current_setting('t.a'));
SELECT pg_temp.check('A reads the space''s channels and members (is_server_member)', format($q$
  (SELECT count(*) >= 1 FROM channels WHERE server_id = %1$L) AND (SELECT count(*) >= 1 FROM members WHERE server_id = %1$L)$q$,
  current_setting('t.s')));
SELECT pg_temp.expect_ok('A posts a message (is_server_member in messages_insert)', format($q$
  INSERT INTO messages (id, channel_id, author_id, content) VALUES (%L, %L, %L, 't218 message')$q$,
  current_setting('t.m'), current_setting('t.c'), current_setting('t.a')));
SELECT pg_temp.check('A reads the message (messages_select)', format($q$(SELECT count(*) = 1 FROM messages WHERE id = %L)$q$, current_setting('t.m')));
SELECT pg_temp.expect_ok('A reacts (reactions_insert)', format($q$INSERT INTO reactions (message_id, user_id, emoji) VALUES (%L, %L, '👍')$q$,
  current_setting('t.m'), current_setting('t.a')));
SELECT pg_temp.check('A reads the reaction (reactions_select)', format($q$(SELECT count(*) = 1 FROM reactions WHERE message_id = %L)$q$, current_setting('t.m')));
SELECT pg_temp.check('A reads an attachment in the space (attachments_member_select)',
  format($q$(SELECT count(*) = 1 FROM message_attachments WHERE id = %L)$q$, current_setting('t.at')));
SELECT pg_temp.expect_ok('A edits a channel (has_role_or_above admin)', format($q$UPDATE channels SET name = name WHERE id = %L$q$, current_setting('t.c')));
SELECT pg_temp.expect_ok('A pins B''s message (has_role_or_above moderator, USING + CHECK)',
  format($q$UPDATE messages SET is_pinned = true WHERE id = %L$q$, current_setting('t.m3')));
SELECT pg_temp.expect_ok('A adds an automod rule (user_has_permission 1048576)', format($q$
  INSERT INTO automod_rules (server_id, name, rule_type) VALUES (%L, 't218 rule', 'word_filter')$q$, current_setting('t.s')));
SELECT pg_temp.check('A reads the automod rule', format($q$(SELECT count(*) = 1 FROM automod_rules WHERE server_id = %L AND name = 't218 rule')$q$,
  current_setting('t.s')));
SELECT pg_temp.expect_ok('A adds a channel category (user_has_permission 1)', format($q$
  INSERT INTO channel_categories (server_id, name) VALUES (%L, 't218 cat')$q$, current_setting('t.s')));
SELECT pg_temp.check('A reads the channel category (is_server_member)', format($q$
  (SELECT count(*) = 1 FROM channel_categories WHERE server_id = %L AND name = 't218 cat')$q$, current_setting('t.s')));
SELECT pg_temp.expect_ok('A adds a channel role override (user_has_permission 512)', format($q$
  INSERT INTO channel_role_overrides (channel_id, role_id, allow, deny) VALUES (%L, %L, 0, 0)$q$, current_setting('t.c'), current_setting('t.r')));
SELECT pg_temp.expect_ok('A mutes B in the space (user_has_permission 67108864)', format($q$
  INSERT INTO mutes (server_id, user_id, muted_by) VALUES (%L, %L, %L)$q$, current_setting('t.s'), current_setting('t.b'), current_setting('t.a')));
SELECT pg_temp.check('A reads the space''s audit log and reports (user_has_permission 8 / 1048576)', format($q$
  (SELECT count(*) >= 1 FROM audit_log WHERE server_id = %1$L) AND (SELECT count(*) >= 1 FROM reports WHERE server_id = %1$L)$q$,
  current_setting('t.s')));
SELECT pg_temp.expect_ok('A updates the space (servers_update)', format($q$UPDATE servers SET name = name WHERE id = %L$q$, current_setting('t.s')));
SELECT pg_temp.expect_ok('A adds a role (roles_insert)', format($q$INSERT INTO roles (id, server_id, name) VALUES (%L, %L, 't218 role')$q$,
  current_setting('t.ro'), current_setting('t.s')));
SELECT pg_temp.expect_ok('A edits the role (roles_update)', format($q$UPDATE roles SET color = '#218218' WHERE id = %L$q$, current_setting('t.ro')));
SELECT pg_temp.expect_ok('A assigns the role (user_roles_insert)', format($q$INSERT INTO user_roles (user_id, role_id) VALUES (%L, %L)$q$,
  current_setting('t.a'), current_setting('t.ro')));
SELECT pg_temp.expect_ok('A removes the role assignment (user_roles_delete)', format($q$DELETE FROM user_roles WHERE user_id = %L AND role_id = %L$q$,
  current_setting('t.a'), current_setting('t.ro')));
SELECT pg_temp.expect_ok('A deletes the role (roles_delete)', format($q$DELETE FROM roles WHERE id = %L$q$, current_setting('t.ro')));

-- DMs
SELECT pg_temp.expect_ok('A creates a DM group (auto-join trigger)', format($q$INSERT INTO direct_message_groups (id) VALUES (%L)$q$, current_setting('t.g')));
SELECT pg_temp.expect_ok('A adds B to the DM (is_dm_member in dm_members_insert)', format($q$
  INSERT INTO direct_message_members (dm_group_id, user_id) VALUES (%L, %L)$q$, current_setting('t.g'), current_setting('t.b')));
SELECT pg_temp.expect_ok('A sends a DM', format($q$INSERT INTO direct_messages (id, dm_group_id, author_id, content) VALUES (%L, %L, %L, 't218 dm')$q$,
  current_setting('t.m2'), current_setting('t.g'), current_setting('t.a')));
SELECT pg_temp.expect_ok('A edits own DM (is_dm_member in dm_messages_update)', format($q$
  UPDATE direct_messages SET content = 't218 dm edited' WHERE id = %L$q$, current_setting('t.m2')));

-- Registration moderation: policy and guard_profile_update both use the helper.
SELECT pg_temp.expect_ok('A (moderator) changes B''s account_status (policy + guard_profile_update)', format($q$
  UPDATE profiles SET account_status = CASE WHEN account_status = 'active' THEN 'pending' ELSE 'active' END WHERE id = %L$q$,
  current_setting('t.b')));
SELECT pg_temp.check('authenticated resolves private helpers by name (USAGE, needed by guard_profile_update)',
  format($q$private.is_server_member(%L, %L)$q$, current_setting('t.s'), current_setting('t.a')));

-- ── B: outside the space, inside the DM, not a registration moderator ─────
SELECT pg_temp.act(current_setting('t.b'));
SELECT pg_temp.check('B sees no channels, members, automod rules, messages or attachments of the space', format($q$
  (SELECT count(*) FROM channels WHERE server_id = %1$L) + (SELECT count(*) FROM members WHERE server_id = %1$L)
  + (SELECT count(*) FROM automod_rules WHERE server_id = %1$L) + (SELECT count(*) FROM messages WHERE id IN (%2$L, %3$L))
  + (SELECT count(*) FROM message_attachments WHERE id = %4$L) = 0$q$,
  current_setting('t.s'), current_setting('t.m'), current_setting('t.m3'), current_setting('t.at')));
SELECT pg_temp.expect_error('B cannot post in the space (42501)', format($q$
  INSERT INTO messages (channel_id, author_id, content) VALUES (%L, %L, 'x')$q$, current_setting('t.c'), current_setting('t.b')), '42501');
SELECT pg_temp.expect_none('B cannot edit a channel', format($q$UPDATE channels SET name = name WHERE id = %L$q$, current_setting('t.c')));
SELECT pg_temp.expect_none('B cannot pin', format($q$UPDATE messages SET is_pinned = false WHERE id = %L$q$, current_setting('t.m')));
SELECT pg_temp.expect_none('B cannot change the space''s members', format($q$UPDATE members SET nickname = nickname WHERE server_id = %L$q$,
  current_setting('t.s')));
SELECT pg_temp.expect_error('B cannot ban in the space (42501)', format($q$
  INSERT INTO bans (server_id, user_id, banned_by) VALUES (%L, %L, %L)$q$, current_setting('t.s'), current_setting('t.a'), current_setting('t.b')), '42501');
SELECT pg_temp.expect_error('B cannot add a role in the space (42501)', format($q$
  INSERT INTO roles (server_id, name) VALUES (%L, 't218 b role')$q$, current_setting('t.s')), '42501');
SELECT pg_temp.check('B reads the DM''s members (2) and the DM (is_dm_member)', format($q$
  (SELECT count(*) = 2 FROM direct_message_members WHERE dm_group_id = %1$L) AND (SELECT count(*) = 1 FROM direct_messages WHERE dm_group_id = %1$L)$q$,
  current_setting('t.g')));
SELECT pg_temp.expect_error('B cannot change own account_status (guard_profile_update, 42501)', format($q$
  UPDATE profiles SET account_status = CASE WHEN account_status = 'active' THEN 'pending' ELSE 'active' END WHERE id = %L$q$,
  current_setting('t.b')), '42501');
SELECT pg_temp.expect_ok('B edits own profile otherwise (guard_profile_update passes)', format($q$
  UPDATE profiles SET updated_at = now() WHERE id = %L$q$, current_setting('t.b')));

-- ── Outsider: no profile, not in the DM ────────────────────────────────────
SELECT pg_temp.act(current_setting('t.n'));
SELECT pg_temp.check('outsider sees no DM members', format($q$(SELECT count(*) = 0 FROM direct_message_members WHERE dm_group_id = %L)$q$,
  current_setting('t.g')));

-- ── A again: members, bans and moderation of someone else's message ────────
RESET ROLE;
INSERT INTO members (server_id, user_id) VALUES (current_setting('t.s')::uuid, current_setting('t.b')::uuid);
SET ROLE authenticated;
SELECT pg_temp.act(current_setting('t.a'));
SELECT pg_temp.expect_ok('A (admin) edits another member (has_role_or_above, members_update)', format($q$
  UPDATE members SET nickname = 't218' WHERE server_id = %L AND user_id = %L$q$, current_setting('t.s'), current_setting('t.b')));
SELECT pg_temp.expect_ok('A (admin) removes another member (has_role_or_above, members_delete)', format($q$
  DELETE FROM members WHERE server_id = %L AND user_id = %L$q$, current_setting('t.s'), current_setting('t.b')));
SELECT pg_temp.expect_ok('A bans B (has_role_or_above moderator, bans_insert)', format($q$
  INSERT INTO bans (server_id, user_id, banned_by) VALUES (%L, %L, %L)$q$, current_setting('t.s'), current_setting('t.b'), current_setting('t.a')));
SELECT pg_temp.check('A reads the ban (is_server_member, bans_select)', format($q$
  (SELECT count(*) = 1 FROM bans WHERE server_id = %L AND user_id = %L)$q$, current_setting('t.s'), current_setting('t.b')));
SELECT pg_temp.expect_ok('A lifts the ban (has_role_or_above admin, bans_delete)', format($q$
  DELETE FROM bans WHERE server_id = %L AND user_id = %L$q$, current_setting('t.s'), current_setting('t.b')));
SELECT pg_temp.expect_ok('A deletes B''s message as moderator (has_role_or_above, messages_delete)', format($q$
  DELETE FROM messages WHERE id = %L$q$, current_setting('t.m3')));

-- ── service_role ────────────────────────────────────────────────────────────
RESET ROLE;
SET ROLE service_role;
SELECT pg_temp.check('service_role calls each private helper', format($q$
  private.is_server_member(%1$L, %2$L) AND private.has_role_or_above(%1$L, %2$L, 'admin')
  AND private.is_dm_member(%3$L, %2$L) AND private.user_has_permission(%1$L, %2$L, 8)
  AND private.is_registration_moderator(%2$L::uuid)$q$,
  current_setting('t.s'), current_setting('t.a'), current_setting('t.g')));

-- ── Realtime: realtime.apply_rls, the per-subscriber check ─────────────────
-- apply_rls sets only request.jwt.claims, but auth.uid() prefers
-- request.jwt.claim.sub, which pg_temp.act() set for the whole transaction:
-- clear both first (Realtime's own connection never sets claim.sub).
RESET ROLE;
SELECT NULL FROM set_config('request.jwt.claim.sub', '', true);
SELECT NULL FROM set_config('request.jwt.claims', '', true);
INSERT INTO realtime.subscription (subscription_id, entity, filters, claims) VALUES
  ('00000000-0000-0000-0000-00000218e0a1', 'public.messages', '{}', json_build_object('sub', current_setting('t.a'), 'role', 'authenticated')::jsonb),
  ('00000000-0000-0000-0000-00000218e0b1', 'public.messages', '{}', json_build_object('sub', current_setting('t.b'), 'role', 'authenticated')::jsonb);
CREATE TEMP TABLE rt_messages AS SELECT * FROM realtime.apply_rls(jsonb_build_object(
  'action', 'I', 'schema', 'public', 'table', 'messages',
  'pk', jsonb_build_array(jsonb_build_object('name', 'id', 'type', 'uuid')),
  'columns', jsonb_build_array(
    jsonb_build_object('name', 'id', 'type', 'uuid', 'value', current_setting('t.m')),
    jsonb_build_object('name', 'channel_id', 'type', 'uuid', 'value', current_setting('t.c')),
    jsonb_build_object('name', 'author_id', 'type', 'uuid', 'value', current_setting('t.a')),
    jsonb_build_object('name', 'content', 'type', 'text', 'value', 't218 message'))), 1048576);
RESET ROLE;
SELECT pg_temp.check('realtime: a new message reaches the member''s subscription, not the outsider''s, no errors', $q$
  (SELECT bool_and(coalesce(cardinality(errors), 0) = 0) FROM rt_messages)
  AND (SELECT bool_or('00000000-0000-0000-0000-00000218e0a1'::uuid = ANY (subscription_ids)) FROM rt_messages)
  AND NOT (SELECT bool_or('00000000-0000-0000-0000-00000218e0b1'::uuid = ANY (subscription_ids)) FROM rt_messages)$q$);

SELECT NULL FROM set_config('request.jwt.claim.sub', '', true);
SELECT NULL FROM set_config('request.jwt.claims', '', true);
INSERT INTO realtime.subscription (subscription_id, entity, filters, claims) VALUES
  ('00000000-0000-0000-0000-00000218e0b2', 'public.direct_messages', '{}', json_build_object('sub', current_setting('t.b'), 'role', 'authenticated')::jsonb),
  ('00000000-0000-0000-0000-00000218e0c2', 'public.direct_messages', '{}', json_build_object('sub', current_setting('t.n'), 'role', 'authenticated')::jsonb);
CREATE TEMP TABLE rt_dms AS SELECT * FROM realtime.apply_rls(jsonb_build_object(
  'action', 'I', 'schema', 'public', 'table', 'direct_messages',
  'pk', jsonb_build_array(jsonb_build_object('name', 'id', 'type', 'uuid')),
  'columns', jsonb_build_array(
    jsonb_build_object('name', 'id', 'type', 'uuid', 'value', current_setting('t.m2')),
    jsonb_build_object('name', 'dm_group_id', 'type', 'uuid', 'value', current_setting('t.g')),
    jsonb_build_object('name', 'author_id', 'type', 'uuid', 'value', current_setting('t.a')),
    jsonb_build_object('name', 'content', 'type', 'text', 'value', 't218 dm edited'))), 1048576);
RESET ROLE;
SELECT pg_temp.check('realtime: a new DM reaches the DM member''s subscription, not the outsider''s, no errors', $q$
  (SELECT bool_and(coalesce(cardinality(errors), 0) = 0) FROM rt_dms)
  AND (SELECT bool_or('00000000-0000-0000-0000-00000218e0b2'::uuid = ANY (subscription_ids)) FROM rt_dms)
  AND NOT (SELECT bool_or('00000000-0000-0000-0000-00000218e0c2'::uuid = ANY (subscription_ids)) FROM rt_dms)$q$);

-- ── Controls: the grants and the schema qualification are load-bearing ─────
-- Without USAGE on private, policies still evaluate (they hold the function's
-- OID), but guard_profile_update can no longer resolve the helper by name.
RESET ROLE;
REVOKE USAGE ON SCHEMA private FROM authenticated;
SET ROLE authenticated;
SELECT pg_temp.act(current_setting('t.a'));
SELECT pg_temp.check('control: without USAGE, policies still evaluate for A',
  format($q$(SELECT count(*) >= 1 FROM channels WHERE server_id = %L)$q$, current_setting('t.s')));
SELECT pg_temp.expect_error('control: without USAGE, the guard_profile_update path fails (42501)', format($q$
  UPDATE profiles SET account_status = CASE WHEN account_status = 'active' THEN 'pending' ELSE 'active' END WHERE id = %L$q$,
  current_setting('t.b')), '42501');
RESET ROLE;
GRANT USAGE ON SCHEMA private TO authenticated;
-- Without EXECUTE, a policy that calls the helper fails for the querying role.
REVOKE EXECUTE ON FUNCTION private.is_server_member(UUID, UUID) FROM PUBLIC, authenticated;
SET ROLE authenticated;
SELECT pg_temp.act(current_setting('t.a'));
SELECT pg_temp.expect_error('control: without EXECUTE, A''s channel read fails (42501)', $q$SELECT count(*) FROM channels$q$, '42501');
RESET ROLE;
GRANT EXECUTE ON FUNCTION private.is_server_member(UUID, UUID) TO PUBLIC, authenticated;
-- An unqualified helper in a new policy fails when the policy is created.
SELECT pg_temp.expect_error('control: an unqualified helper in a new policy fails at CREATE (42883)',
  $q$CREATE POLICY t218 ON channels FOR DELETE USING (is_server_member(server_id, auth.uid()))$q$, '42883');

RESET ROLE;
SELECT (CASE WHEN ok THEN 'PASS ' ELSE 'FAIL ' END) || name FROM pg_temp.results;
SELECT format('SUMMARY %s/%s %s', count(*) FILTER (WHERE ok), count(*), CASE WHEN bool_and(ok) THEN 'PASS' ELSE 'FAIL' END)
FROM pg_temp.results;
ROLLBACK;
