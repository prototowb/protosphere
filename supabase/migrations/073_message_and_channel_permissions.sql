-- Migration 073: extra roles count for messages and channels; polls and events
-- can be deleted (PTSPH-236)
--
--   Moderating   the base role moderator and above, or a role with "Manage
--                Messages": delete and pin messages of others, close and delete
--                polls, make and delete events.
--   Channels     the base role admin and above, or a role with "Manage
--                Channels": create, change, order and delete them.
--   Messages     only the author changes the text. A message stays in its
--                channel, with its author and its date.
--   Channels     stay in their space.
--   Polls and    the author, while a member of the space, and moderators delete
--   events       them, with answers, votes and replies.
--
-- Apply it before deploying the app. The older app works with it.
--
-- Idempotent.

-- "Manage Messages" is bit 20: 1048576.
CREATE OR REPLACE FUNCTION private.can_moderate(p_server_id UUID, p_user_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT private.has_role_or_above(p_server_id, p_user_id, 'moderator')
    OR private.user_has_permission(p_server_id, p_user_id, 1048576);
$$;

-- "Manage Channels" is bit 9: 512.
CREATE OR REPLACE FUNCTION private.can_manage_channels(p_server_id UUID, p_user_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT private.has_role_or_above(p_server_id, p_user_id, 'admin')
    OR private.user_has_permission(p_server_id, p_user_id, 512);
$$;

REVOKE ALL ON FUNCTION private.can_moderate(UUID, UUID), private.can_manage_channels(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.can_moderate(UUID, UUID), private.can_manage_channels(UUID, UUID) TO authenticated, service_role;

-- ── Messages ────────────────────────────────────────────────────────────────
DROP POLICY IF EXISTS "messages_delete" ON messages;
CREATE POLICY "messages_delete" ON messages
  FOR DELETE TO authenticated
  USING (author_id = auth.uid() OR EXISTS (
    SELECT 1 FROM channels c WHERE c.id = messages.channel_id AND private.can_moderate(c.server_id, auth.uid())
  ));

DROP POLICY IF EXISTS "messages_pin_by_moderator" ON messages;
CREATE POLICY "messages_pin_by_moderator" ON messages
  FOR UPDATE TO authenticated
  USING (EXISTS (
    SELECT 1 FROM channels c WHERE c.id = messages.channel_id AND private.can_moderate(c.server_id, auth.uid())
  ));

REVOKE UPDATE ON messages FROM PUBLIC, anon, authenticated;
GRANT UPDATE (content, edited_at, is_pinned, expires_at, forum_post_id) ON messages TO authenticated;

-- Policies don't see which columns change.
CREATE OR REPLACE FUNCTION private.guard_message_text()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF current_user IN ('authenticated', 'anon') AND OLD.author_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'only the author changes the text of a message' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.guard_message_text() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS guard_message_text ON messages;
CREATE TRIGGER guard_message_text
  BEFORE UPDATE ON messages
  FOR EACH ROW
  WHEN (NEW.content IS DISTINCT FROM OLD.content OR NEW.edited_at IS DISTINCT FROM OLD.edited_at)
  EXECUTE FUNCTION private.guard_message_text();

-- ── Channels ────────────────────────────────────────────────────────────────
DROP POLICY IF EXISTS "channels_insert" ON channels;
CREATE POLICY "channels_insert" ON channels
  FOR INSERT TO authenticated
  WITH CHECK (private.can_manage_channels(server_id, auth.uid()));

DROP POLICY IF EXISTS "channels_update" ON channels;
CREATE POLICY "channels_update" ON channels
  FOR UPDATE TO authenticated
  USING (private.can_manage_channels(server_id, auth.uid()));

DROP POLICY IF EXISTS "channels_delete" ON channels;
CREATE POLICY "channels_delete" ON channels
  FOR DELETE TO authenticated
  USING (private.can_manage_channels(server_id, auth.uid()));

REVOKE UPDATE ON channels FROM PUBLIC, anon, authenticated;
GRANT UPDATE (name, description, slowmode_seconds, position, category_id) ON channels TO authenticated;

-- ── Polls and events ────────────────────────────────────────────────────────
-- The two rules of 072 that name moderators, with the same meaning.
DROP POLICY IF EXISTS "polls_update" ON polls;
CREATE POLICY "polls_update" ON polls
  FOR UPDATE TO authenticated
  USING (closed_at IS NULL AND EXISTS (
    SELECT 1 FROM channels c
    WHERE c.id = polls.channel_id AND (
      (polls.created_by = auth.uid() AND private.is_server_member(c.server_id, auth.uid()))
      OR private.can_moderate(c.server_id, auth.uid())
    )
  ))
  WITH CHECK (closed_at IS NOT NULL);

DROP POLICY IF EXISTS "events_insert" ON events;
CREATE POLICY "events_insert" ON events
  FOR INSERT TO authenticated
  WITH CHECK (
    created_by = auth.uid()
    AND private.can_moderate(server_id, auth.uid())
    AND (channel_id IS NULL OR EXISTS (
      SELECT 1 FROM channels c WHERE c.id = events.channel_id AND c.server_id = events.server_id
    ))
  );

DROP POLICY IF EXISTS "polls_delete" ON polls;
CREATE POLICY "polls_delete" ON polls
  FOR DELETE TO authenticated
  USING (EXISTS (
    SELECT 1 FROM channels c
    WHERE c.id = polls.channel_id AND (
      (polls.created_by = auth.uid() AND private.is_server_member(c.server_id, auth.uid()))
      OR private.can_moderate(c.server_id, auth.uid())
    )
  ));

DROP POLICY IF EXISTS "events_delete" ON events;
CREATE POLICY "events_delete" ON events
  FOR DELETE TO authenticated
  USING (
    (created_by = auth.uid() AND private.is_server_member(server_id, auth.uid()))
    OR private.can_moderate(server_id, auth.uid())
  );
