-- Migration 062: the insert rule of members states role, space and bans
-- (PTSPH-224)
--
-- A signed-in user adds the row for themselves, and it is one of these:
--
--   owner   in a space that belongs to them (the app adds it with a new space)
--   member  in a space that belongs to them, or in a public or restricted space
--           they are not banned from
--
-- Every other role is given afterwards by an admin of the space
-- (members_update). service_role is not affected.
--
-- The check lives in a SECURITY DEFINER helper because the policies of bans and
-- servers hide rows from somebody who is not a member yet.
--
-- Idempotent.

CREATE OR REPLACE FUNCTION private.can_join_space(p_server_id UUID, p_user_id UUID, p_role TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM servers s
    WHERE s.id = p_server_id
      AND (
        (s.owner_id = p_user_id AND p_role IN ('owner', 'member'))
        OR (
          p_role = 'member'
          AND s.visibility IN ('public', 'restricted')
          AND NOT EXISTS (SELECT 1 FROM bans b WHERE b.server_id = s.id AND b.user_id = p_user_id)
        )
      )
  );
$$;

REVOKE ALL ON FUNCTION private.can_join_space(UUID, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.can_join_space(UUID, UUID, TEXT) TO authenticated, service_role;

DROP POLICY IF EXISTS "members_insert" ON members;
CREATE POLICY "members_insert" ON members
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id AND private.can_join_space(server_id, user_id, role));
