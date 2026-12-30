-- Migration 074: muting, categories, roles for new members, lifting bans,
-- names of new accounts (PTSPH-237)
--
--   Muting       the base role moderator and above, or a role with "Mute
--                Members", under the same limits as removing a member: plain
--                members only, admins also moderators, nobody the owner. A
--                muted person writes no messages, forum posts, comments or
--                polls in that space and changes no text there, until the
--                mute is lifted or runs out. They see their own mute, the
--                people who may mute see all of them.
--   Categories   the base role admin and above, or a role with "Manage
--                Categories" or "Manage Space". They stay in their space.
--   New members  get every role marked "Auto-assign to new members".
--   Bans         are lifted by admins, "Ban Members" and "Manage Bans".
--   New accounts the username comes from the name at the provider, not from
--                the email address, and a name that is taken gets an addition.
--
-- Apply it before deploying the app. The older app works with it.
--
-- Idempotent.

-- ── Who may act on whom ─────────────────────────────────────────────────────
-- What 071 says for removing members, for any one permission.
CREATE OR REPLACE FUNCTION private.can_sanction(p_server_id UUID, p_user_id UUID, p_target_id UUID, p_permission BIGINT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT private.can_act_on_member(p_server_id, p_user_id, p_target_id)
    AND (
      private.has_role_or_above(p_server_id, p_user_id, 'admin')
      OR (
        (private.has_role_or_above(p_server_id, p_user_id, 'moderator')
          OR private.held_permissions(p_server_id, p_user_id) & p_permission <> 0)
        AND NOT private.has_role_or_above(p_server_id, p_target_id, 'moderator')
        AND private.held_permissions(p_server_id, p_target_id) & ~4297523456 = 0
      )
    );
$$;

-- "Kick Members" is bit 24: 16777216.
CREATE OR REPLACE FUNCTION private.can_kick(p_server_id UUID, p_user_id UUID, p_target_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT private.can_sanction(p_server_id, p_user_id, p_target_id, 16777216);
$$;

-- "Mute Members" is bit 26: 67108864.
CREATE OR REPLACE FUNCTION private.can_mute(p_server_id UUID, p_user_id UUID, p_target_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT private.can_sanction(p_server_id, p_user_id, p_target_id, 67108864);
$$;

CREATE OR REPLACE FUNCTION private.is_muted(p_server_id UUID, p_user_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM mutes
    WHERE server_id = p_server_id AND user_id = p_user_id AND (expires_at IS NULL OR expires_at > now())
  );
$$;

-- "Manage Space" is bit 0 and "Manage Categories" bit 10: 1025 is either.
CREATE OR REPLACE FUNCTION private.can_manage_categories(p_server_id UUID, p_user_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT private.has_role_or_above(p_server_id, p_user_id, 'admin')
    OR private.user_has_permission(p_server_id, p_user_id, 1025);
$$;

REVOKE ALL ON FUNCTION private.can_sanction(UUID, UUID, UUID, BIGINT), private.can_kick(UUID, UUID, UUID),
  private.can_mute(UUID, UUID, UUID), private.is_muted(UUID, UUID), private.can_manage_categories(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.can_sanction(UUID, UUID, UUID, BIGINT), private.can_kick(UUID, UUID, UUID),
  private.can_mute(UUID, UUID, UUID), private.is_muted(UUID, UUID), private.can_manage_categories(UUID, UUID) TO authenticated, service_role;

-- ── Mutes ───────────────────────────────────────────────────────────────────
DROP POLICY IF EXISTS "mutes_select" ON mutes;
CREATE POLICY "mutes_select" ON mutes
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR private.has_role_or_above(server_id, auth.uid(), 'moderator')
    OR private.user_has_permission(server_id, auth.uid(), 67108864)
  );

DROP POLICY IF EXISTS "mutes_insert" ON mutes;
CREATE POLICY "mutes_insert" ON mutes
  FOR INSERT TO authenticated
  WITH CHECK (
    muted_by = auth.uid()
    AND private.is_server_member(server_id, user_id)
    AND private.can_mute(server_id, auth.uid(), user_id)
  );

DROP POLICY IF EXISTS "mutes_update" ON mutes;
CREATE POLICY "mutes_update" ON mutes
  FOR UPDATE TO authenticated
  USING (private.can_mute(server_id, auth.uid(), user_id))
  WITH CHECK (muted_by = auth.uid() AND private.can_mute(server_id, auth.uid(), user_id));

DROP POLICY IF EXISTS "mutes_delete" ON mutes;
CREATE POLICY "mutes_delete" ON mutes
  FOR DELETE TO authenticated
  USING (private.can_mute(server_id, auth.uid(), user_id));

-- Restrictive: they come on top of the rules for writing, whatever those allow.
-- USING (true) leaves reading and deleting alone.
DROP POLICY IF EXISTS "messages_not_muted" ON messages;
CREATE POLICY "messages_not_muted" ON messages
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (true)
  WITH CHECK (NOT EXISTS (
    SELECT 1 FROM channels c WHERE c.id = messages.channel_id AND private.is_muted(c.server_id, auth.uid())
  ));

-- Deleting a post or a comment is an update that marks it as deleted.
DROP POLICY IF EXISTS "forum_posts_not_muted" ON forum_posts;
CREATE POLICY "forum_posts_not_muted" ON forum_posts
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (true)
  WITH CHECK (is_deleted OR NOT private.is_muted(space_id, auth.uid()));

DROP POLICY IF EXISTS "forum_comments_not_muted" ON forum_comments;
CREATE POLICY "forum_comments_not_muted" ON forum_comments
  AS RESTRICTIVE FOR ALL TO authenticated
  USING (true)
  WITH CHECK (is_deleted OR NOT EXISTS (
    SELECT 1 FROM forum_posts p WHERE p.id = forum_comments.post_id AND private.is_muted(p.space_id, auth.uid())
  ));

DROP POLICY IF EXISTS "polls_not_muted" ON polls;
CREATE POLICY "polls_not_muted" ON polls
  AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (NOT EXISTS (
    SELECT 1 FROM channels c WHERE c.id = polls.channel_id AND private.is_muted(c.server_id, auth.uid())
  ));

DROP POLICY IF EXISTS "poll_options_not_muted" ON poll_options;
CREATE POLICY "poll_options_not_muted" ON poll_options
  AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (NOT EXISTS (
    SELECT 1 FROM polls p JOIN channels c ON c.id = p.channel_id
    WHERE p.id = poll_options.poll_id AND private.is_muted(c.server_id, auth.uid())
  ));

-- As in 065, plus the mute: a function that writes for somebody has to ask
-- itself, the policies don't apply to it. Opening a discussion that is there
-- already writes nothing.
CREATE OR REPLACE FUNCTION public.discuss_board(p_board_id UUID, p_body TEXT DEFAULT NULL)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v boards; v_post UUID;
BEGIN
  SELECT * INTO v FROM boards WHERE id = p_board_id AND status = 'published' FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'board not found' USING ERRCODE = 'P0002';
  END IF;
  IF NOT private.is_server_member(v.space_id, auth.uid()) THEN
    RAISE EXCEPTION 'join the space to discuss its boards' USING ERRCODE = '42501';
  END IF;
  SELECT id INTO v_post FROM forum_posts WHERE id = v.discussion_id AND NOT is_deleted;
  IF v_post IS NULL THEN
    IF private.is_muted(v.space_id, auth.uid()) THEN
      RAISE EXCEPTION 'you are muted in this space' USING ERRCODE = '42501';
    END IF;
    INSERT INTO forum_posts (space_id, type, title, body, created_by)
    VALUES (v.space_id, 'thread', v.title, left(p_body, 4000), auth.uid())
    RETURNING id INTO v_post;
    UPDATE boards SET discussion_id = v_post WHERE id = p_board_id;
  END IF;
  RETURN v_post;
END;
$$;

-- ── Bans ────────────────────────────────────────────────────────────────────
-- "Ban Members" is bit 25 and "Manage Bans" bit 27: 167772160 is either.
DROP POLICY IF EXISTS "bans_delete" ON bans;
CREATE POLICY "bans_delete" ON bans
  FOR DELETE TO authenticated
  USING (
    private.has_role_or_above(server_id, auth.uid(), 'admin')
    OR private.user_has_permission(server_id, auth.uid(), 167772160)
  );

-- ── Categories ──────────────────────────────────────────────────────────────
DROP POLICY IF EXISTS "channel_categories_insert" ON channel_categories;
CREATE POLICY "channel_categories_insert" ON channel_categories
  FOR INSERT TO authenticated
  WITH CHECK (private.can_manage_categories(server_id, auth.uid()));

DROP POLICY IF EXISTS "channel_categories_update" ON channel_categories;
CREATE POLICY "channel_categories_update" ON channel_categories
  FOR UPDATE TO authenticated
  USING (private.can_manage_categories(server_id, auth.uid()));

DROP POLICY IF EXISTS "channel_categories_delete" ON channel_categories;
CREATE POLICY "channel_categories_delete" ON channel_categories
  FOR DELETE TO authenticated
  USING (private.can_manage_categories(server_id, auth.uid()));

REVOKE UPDATE ON channel_categories FROM PUBLIC, anon, authenticated;
GRANT UPDATE (name, position) ON channel_categories TO authenticated;

-- ── Roles for new members ───────────────────────────────────────────────────
-- New members can't give themselves a role (071), so the database does it,
-- however they came in.
CREATE OR REPLACE FUNCTION private.give_default_roles()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  INSERT INTO user_roles (user_id, role_id)
  SELECT NEW.user_id, r.id FROM roles r WHERE r.server_id = NEW.server_id AND r.is_default
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.give_default_roles() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS members_give_default_roles ON members;
CREATE TRIGGER members_give_default_roles
  AFTER INSERT ON members
  FOR EACH ROW EXECUTE FUNCTION private.give_default_roles();

-- ── New accounts ────────────────────────────────────────────────────────────
-- A username chosen in the sign-up form is taken as it is, or refused. Any
-- other one is made here: it must fit (3 to 32 letters, digits, underscores)
-- and must never be the reason that an account can't be created.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $$
DECLARE
  v_meta     JSONB := COALESCE(NEW.raw_user_meta_data, '{}'::jsonb);
  v_id       TEXT := replace(NEW.id::text, '-', '');
  v_full     TEXT := COALESCE(NULLIF(btrim(v_meta->>'full_name'), ''), NULLIF(btrim(v_meta->>'name'), ''));
  v_username TEXT := NULLIF(v_meta->>'username', '');
BEGIN
  IF v_username IS NOT NULL THEN
    INSERT INTO public.profiles (id, username, display_name)
    VALUES (NEW.id, v_username, left(COALESCE(v_full, v_username), 48));
    RETURN NEW;
  END IF;

  -- The login name at the provider, the full name, then the email address.
  SELECT c.name INTO v_username
  FROM unnest(ARRAY[v_meta->>'user_name', v_meta->>'preferred_username', v_full, split_part(COALESCE(NEW.email, ''), '@', 1)])
         WITH ORDINALITY AS a(raw, n),
       LATERAL (SELECT btrim(left(btrim(regexp_replace(a.raw, '[^a-zA-Z0-9_]+', '_', 'g'), '_'), 32), '_') AS name) c
  WHERE char_length(c.name) >= 3
  ORDER BY a.n LIMIT 1;
  v_username := COALESCE(v_username, 'user_' || left(v_id, 8));

  INSERT INTO public.profiles (id, username, display_name)
  VALUES (NEW.id, v_username, left(COALESCE(v_full, v_username), 48))
  ON CONFLICT (username) DO NOTHING;
  IF NOT FOUND THEN
    INSERT INTO public.profiles (id, username, display_name)
    VALUES (NEW.id, left(v_username, 23) || '_' || right(v_id, 8), left(COALESCE(v_full, v_username), 48));
  END IF;
  RETURN NEW;
END;
$$;
