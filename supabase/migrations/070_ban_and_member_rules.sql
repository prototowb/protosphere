-- Migration 070: one rule for banning, removing and changing members (PTSPH-233)
--
--   Who may ban    the space's owner, admins and roles with "Ban Members".
--   Whom           nobody can act on themselves or on the space's owner. People
--                  who may ban are for the owner only.
--   What it does   a ban ends the membership, and with it the roles (068).
--
-- The second line also holds for removing a member and changing a member's role;
-- both still need an admin. Leaving a space stays possible for everybody.
--
-- Apply it before deploying the app. The older app works with it.

-- "Ban Members" is bit 25: 33554432.
CREATE FUNCTION private.can_ban(p_server_id UUID, p_user_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (SELECT 1 FROM servers WHERE id = p_server_id AND owner_id = p_user_id)
    OR private.has_role_or_above(p_server_id, p_user_id, 'admin')
    OR private.user_has_permission(p_server_id, p_user_id, 33554432);
$$;

CREATE FUNCTION private.can_act_on_member(p_server_id UUID, p_user_id UUID, p_target_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM servers s
    WHERE s.id = p_server_id
      AND p_target_id NOT IN (p_user_id, s.owner_id)
      AND (s.owner_id = p_user_id OR NOT private.can_ban(p_server_id, p_target_id))
  );
$$;

REVOKE ALL ON FUNCTION private.can_ban(UUID, UUID), private.can_act_on_member(UUID, UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.can_ban(UUID, UUID), private.can_act_on_member(UUID, UUID, UUID) TO authenticated, service_role;

-- ── Rules ───────────────────────────────────────────────────────────────────
DROP POLICY "bans_insert" ON bans;
CREATE POLICY "bans_insert" ON bans
  FOR INSERT TO authenticated
  WITH CHECK (
    banned_by = auth.uid()
    AND private.can_ban(server_id, auth.uid())
    AND private.can_act_on_member(server_id, auth.uid(), user_id)
  );

DROP POLICY "members_delete" ON members;
CREATE POLICY "members_delete" ON members
  FOR DELETE TO authenticated
  USING (
    user_id = auth.uid()
    OR (private.has_role_or_above(server_id, auth.uid(), 'admin') AND private.can_act_on_member(server_id, auth.uid(), user_id))
  );

DROP POLICY "members_update" ON members;
CREATE POLICY "members_update" ON members
  FOR UPDATE TO authenticated
  USING (private.has_role_or_above(server_id, auth.uid(), 'admin') AND private.can_act_on_member(server_id, auth.uid(), user_id))
  WITH CHECK (private.has_role_or_above(server_id, auth.uid(), 'admin') AND private.can_act_on_member(server_id, auth.uid(), user_id));

-- ── A ban ends the membership ───────────────────────────────────────────────
CREATE FUNCTION private.remove_banned_member()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  DELETE FROM members WHERE server_id = NEW.server_id AND user_id = NEW.user_id;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.remove_banned_member() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER bans_remove_member
  AFTER INSERT ON bans
  FOR EACH ROW EXECUTE FUNCTION private.remove_banned_member();

-- Existing rows follow the same rule. Bans on owners go first, so that the
-- second statement never touches an owner.
DELETE FROM bans b USING servers s WHERE s.id = b.server_id AND s.owner_id = b.user_id;
DELETE FROM members m USING bans b WHERE b.server_id = m.server_id AND b.user_id = m.user_id;
