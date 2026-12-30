-- Migration 071: roles and kicking follow what people hold (PTSPH-234)
--
--   Handing out   with "Manage Roles", people create, change and give roles whose
--                 permissions they hold themselves. System roles are made by the
--                 space's owner.
--   Taking away   the same. Roles that allow banning, and the roles of people who
--                 may ban, are for the owner only, like those people (070).
--   Kicking       admins as before. Moderators and roles with "Kick Members" may
--                 remove plain members: base role member, and no role that gives
--                 them more than every member has.
--   Memberships   of an existing one, admins change the role and the nickname,
--                 nothing else. Only the owner gives the base role owner.
--
-- "Hold" means through the roles of the space; the base role doesn't count. The
-- space's owner and administrators hold everything.
--
-- Apply it before deploying the app. The older app works with it.

-- What a member's roles allow, as one number: -1 is everything, 4297523456 what
-- every member has (the "Member" role). 0 for people outside the space.
CREATE FUNCTION private.held_permissions(p_server_id UUID, p_user_id UUID)
RETURNS BIGINT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT CASE
    WHEN EXISTS (SELECT 1 FROM servers WHERE id = p_server_id AND owner_id = p_user_id) THEN -1
    WHEN NOT EXISTS (SELECT 1 FROM members WHERE server_id = p_server_id AND user_id = p_user_id) THEN 0
    WHEN private.user_has_permission(p_server_id, p_user_id, 1099511627776) THEN -1
    ELSE 4297523456 | coalesce((
      SELECT bit_or(r.permissions) FROM user_roles ur JOIN roles r ON r.id = ur.role_id
      WHERE ur.user_id = p_user_id AND r.server_id = p_server_id
    ), 0)
  END;
$$;

-- "Manage Roles" is bit 1: 2.
CREATE FUNCTION private.can_grant(p_server_id UUID, p_user_id UUID, p_permissions BIGINT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT h.held & 2 <> 0 AND p_permissions & ~h.held = 0
  FROM (SELECT private.held_permissions(p_server_id, p_user_id) AS held) h;
$$;

-- "Ban Members" and "Administrator" together are 1099545182208.
CREATE FUNCTION private.can_change_role(p_server_id UUID, p_user_id UUID, p_permissions BIGINT, p_is_system BOOLEAN)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (SELECT 1 FROM servers WHERE id = p_server_id AND owner_id = p_user_id)
    OR (NOT p_is_system AND p_permissions & 1099545182208 = 0 AND private.can_grant(p_server_id, p_user_id, p_permissions));
$$;

-- "Kick Members" is bit 24: 16777216.
CREATE FUNCTION private.can_kick(p_server_id UUID, p_user_id UUID, p_target_id UUID)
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
          OR private.held_permissions(p_server_id, p_user_id) & 16777216 <> 0)
        AND NOT private.has_role_or_above(p_server_id, p_target_id, 'moderator')
        AND private.held_permissions(p_server_id, p_target_id) & ~4297523456 = 0
      )
    );
$$;

REVOKE ALL ON FUNCTION private.held_permissions(UUID, UUID), private.can_grant(UUID, UUID, BIGINT),
  private.can_change_role(UUID, UUID, BIGINT, BOOLEAN), private.can_kick(UUID, UUID, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.can_grant(UUID, UUID, BIGINT), private.can_change_role(UUID, UUID, BIGINT, BOOLEAN),
  private.can_kick(UUID, UUID, UUID) TO authenticated, service_role;

-- ── Roles ───────────────────────────────────────────────────────────────────
DROP POLICY "roles_insert" ON roles;
CREATE POLICY "roles_insert" ON roles
  FOR INSERT TO authenticated
  WITH CHECK (
    private.can_grant(server_id, auth.uid(), permissions)
    AND (NOT is_system OR EXISTS (SELECT 1 FROM servers s WHERE s.id = server_id AND s.owner_id = auth.uid()))
  );

DROP POLICY "roles_update" ON roles;
CREATE POLICY "roles_update" ON roles
  FOR UPDATE TO authenticated
  USING (private.can_change_role(server_id, auth.uid(), permissions, is_system))
  WITH CHECK (
    private.can_grant(server_id, auth.uid(), permissions)
    AND (NOT is_system OR EXISTS (SELECT 1 FROM servers s WHERE s.id = server_id AND s.owner_id = auth.uid()))
  );

DROP POLICY "roles_delete" ON roles;
CREATE POLICY "roles_delete" ON roles
  FOR DELETE TO authenticated
  USING (NOT is_system AND private.can_change_role(server_id, auth.uid(), permissions, is_system));

-- ── Who has which role ──────────────────────────────────────────────────────
DROP POLICY "user_roles_insert" ON user_roles;
CREATE POLICY "user_roles_insert" ON user_roles
  FOR INSERT TO authenticated
  WITH CHECK (EXISTS (
    SELECT 1 FROM roles r
    WHERE r.id = role_id AND private.can_grant(r.server_id, auth.uid(), r.permissions)
  ));

DROP POLICY "user_roles_delete" ON user_roles;
CREATE POLICY "user_roles_delete" ON user_roles
  FOR DELETE TO authenticated
  USING (EXISTS (
    SELECT 1 FROM roles r
    WHERE r.id = role_id
      AND private.can_grant(r.server_id, auth.uid(), r.permissions)
      AND (user_id = auth.uid() OR private.can_act_on_member(r.server_id, auth.uid(), user_id))
  ));

-- ── Memberships ─────────────────────────────────────────────────────────────
DROP POLICY "members_delete" ON members;
CREATE POLICY "members_delete" ON members
  FOR DELETE TO authenticated
  USING (user_id = auth.uid() OR private.can_kick(server_id, auth.uid(), user_id));

DROP POLICY "members_update" ON members;
CREATE POLICY "members_update" ON members
  FOR UPDATE TO authenticated
  USING (private.has_role_or_above(server_id, auth.uid(), 'admin') AND private.can_act_on_member(server_id, auth.uid(), user_id))
  WITH CHECK (
    private.has_role_or_above(server_id, auth.uid(), 'admin')
    AND private.can_act_on_member(server_id, auth.uid(), user_id)
    AND (role <> 'owner' OR EXISTS (SELECT 1 FROM servers s WHERE s.id = server_id AND s.owner_id = auth.uid()))
  );

REVOKE UPDATE ON members FROM anon, authenticated;
GRANT UPDATE (role, nickname) ON members TO authenticated;
