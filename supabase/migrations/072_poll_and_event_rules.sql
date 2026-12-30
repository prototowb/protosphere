-- Migration 072: the write rules of polls and events state membership and
-- columns (PTSPH-235)
--
-- Reading polls and events needs membership in their space. The same now holds
-- for writing, as in the forum (066):
--
--   Polls     every member makes them. The answers come from the poll's author.
--             The author or a moderator closes a poll, and it stays closed.
--   Votes     for an answer of the same poll, while it is open.
--   Events    made by moderators, as the app offers it. The channel belongs to
--             the same space.
--   Replies   by members, for themselves.
--   Roles     are given to members of the role's space only.
--
-- "Moderators" are the base role moderator and above, and roles with "Manage
-- Messages" (bit 20: 1048576).
--
-- Votes and replies keep table-wide UPDATE, because an upsert names every
-- column; their policies check the new row instead. The rules for reading are
-- unchanged.
--
-- Apply it before deploying the app. The older app works with it.
--
-- Idempotent.

-- ── Polls ───────────────────────────────────────────────────────────────────
DROP POLICY IF EXISTS "polls_insert" ON polls;
CREATE POLICY "polls_insert" ON polls
  FOR INSERT TO authenticated
  WITH CHECK (created_by = auth.uid() AND EXISTS (
    SELECT 1 FROM channels c
    WHERE c.id = polls.channel_id AND private.is_server_member(c.server_id, auth.uid())
  ));

DROP POLICY IF EXISTS "polls_update" ON polls;
CREATE POLICY "polls_update" ON polls
  FOR UPDATE TO authenticated
  USING (closed_at IS NULL AND EXISTS (
    SELECT 1 FROM channels c
    WHERE c.id = polls.channel_id AND (
      (polls.created_by = auth.uid() AND private.is_server_member(c.server_id, auth.uid()))
      OR private.has_role_or_above(c.server_id, auth.uid(), 'moderator')
      OR private.user_has_permission(c.server_id, auth.uid(), 1048576)
    )
  ))
  WITH CHECK (closed_at IS NOT NULL);

REVOKE INSERT, UPDATE ON polls FROM PUBLIC, anon, authenticated;
GRANT INSERT (channel_id, question, created_by) ON polls TO authenticated;
GRANT UPDATE (closed_at) ON polls TO authenticated;

-- ── Answers ─────────────────────────────────────────────────────────────────
DROP POLICY IF EXISTS "poll_options_insert" ON poll_options;
CREATE POLICY "poll_options_insert" ON poll_options
  FOR INSERT TO authenticated
  WITH CHECK (EXISTS (
    SELECT 1 FROM polls p JOIN channels c ON c.id = p.channel_id
    WHERE p.id = poll_options.poll_id AND p.created_by = auth.uid() AND p.closed_at IS NULL
      AND private.is_server_member(c.server_id, auth.uid())
  ));

REVOKE INSERT, UPDATE ON poll_options FROM PUBLIC, anon, authenticated;
GRANT INSERT (poll_id, text, position) ON poll_options TO authenticated;

-- ── Votes ───────────────────────────────────────────────────────────────────
DROP POLICY IF EXISTS "poll_votes_insert" ON poll_votes;
CREATE POLICY "poll_votes_insert" ON poll_votes
  FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid() AND EXISTS (
    SELECT 1 FROM poll_options o JOIN polls p ON p.id = o.poll_id JOIN channels c ON c.id = p.channel_id
    WHERE o.id = poll_votes.option_id AND o.poll_id = poll_votes.poll_id AND p.closed_at IS NULL
      AND private.is_server_member(c.server_id, auth.uid())
  ));

-- The old row counts too: a vote doesn't leave a closed poll.
DROP POLICY IF EXISTS "poll_votes_update" ON poll_votes;
CREATE POLICY "poll_votes_update" ON poll_votes
  FOR UPDATE TO authenticated
  USING (user_id = auth.uid() AND EXISTS (
    SELECT 1 FROM polls p WHERE p.id = poll_votes.poll_id AND p.closed_at IS NULL
  ))
  WITH CHECK (user_id = auth.uid() AND EXISTS (
    SELECT 1 FROM poll_options o JOIN polls p ON p.id = o.poll_id JOIN channels c ON c.id = p.channel_id
    WHERE o.id = poll_votes.option_id AND o.poll_id = poll_votes.poll_id AND p.closed_at IS NULL
      AND private.is_server_member(c.server_id, auth.uid())
  ));

REVOKE INSERT, UPDATE ON poll_votes FROM PUBLIC, anon;

-- ── Events ──────────────────────────────────────────────────────────────────
DROP POLICY IF EXISTS "events_insert" ON events;
CREATE POLICY "events_insert" ON events
  FOR INSERT TO authenticated
  WITH CHECK (
    created_by = auth.uid()
    AND (private.has_role_or_above(server_id, auth.uid(), 'moderator')
      OR private.user_has_permission(server_id, auth.uid(), 1048576))
    AND (channel_id IS NULL OR EXISTS (
      SELECT 1 FROM channels c WHERE c.id = events.channel_id AND c.server_id = events.server_id
    ))
  );

REVOKE INSERT, UPDATE ON events FROM PUBLIC, anon, authenticated;
GRANT INSERT (server_id, channel_id, title, description, start_at, end_at, created_by) ON events TO authenticated;

-- ── Replies to events ───────────────────────────────────────────────────────
DROP POLICY IF EXISTS "event_rsvps_insert" ON event_rsvps;
CREATE POLICY "event_rsvps_insert" ON event_rsvps
  FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid() AND EXISTS (
    SELECT 1 FROM events e
    WHERE e.id = event_rsvps.event_id AND private.is_server_member(e.server_id, auth.uid())
  ));

DROP POLICY IF EXISTS "event_rsvps_update" ON event_rsvps;
CREATE POLICY "event_rsvps_update" ON event_rsvps
  FOR UPDATE TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid() AND EXISTS (
    SELECT 1 FROM events e
    WHERE e.id = event_rsvps.event_id AND private.is_server_member(e.server_id, auth.uid())
  ));

REVOKE INSERT, UPDATE ON event_rsvps FROM PUBLIC, anon;

-- ── Who has which role ──────────────────────────────────────────────────────
DROP POLICY IF EXISTS "user_roles_insert" ON user_roles;
CREATE POLICY "user_roles_insert" ON user_roles
  FOR INSERT TO authenticated
  WITH CHECK (EXISTS (
    SELECT 1 FROM roles r
    WHERE r.id = user_roles.role_id
      AND private.can_grant(r.server_id, auth.uid(), r.permissions)
      AND private.is_server_member(r.server_id, user_roles.user_id)
  ));
