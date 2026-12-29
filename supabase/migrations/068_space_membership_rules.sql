-- Migration 068: roles, invite codes and ownership follow the membership rules
-- (PTSPH-230)
--
--   Roles          count only for members of the space and end with the
--                  membership. Somebody who comes back starts without roles.
--   Invite codes   live in space_invite_codes, readable by members. Joining a
--                  restricted or private space goes through join_space(), which
--                  checks the code. servers.invite_code is gone.
--   Spaces         are visible to their owner before the owner is a member, so
--                  creating a private space works.
--   Community      a community that is set up is never given to the next account
--                  that signs up. If it loses its owner, set a new one as
--                  postgres: UPDATE community_settings SET owner_id = '<id>';
--
-- Deploy the app right after it: the older app reads servers.invite_code.

-- ── Roles ───────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION private.user_has_permission(p_server_id UUID, p_user_id UUID, p_permission BIGINT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM user_roles ur
    JOIN roles r ON r.id = ur.role_id
    JOIN members m ON m.server_id = r.server_id AND m.user_id = ur.user_id
    WHERE ur.user_id = p_user_id
      AND r.server_id = p_server_id
      AND (
        -- ADMINISTRATOR bit (1 << 40 = 1099511627776) bypasses all checks
        (r.permissions & 1099511627776) <> 0
        OR
        (r.permissions & p_permission) <> 0
      )
  );
$$;

CREATE FUNCTION private.remove_roles_of_former_member()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  DELETE FROM user_roles ur USING roles r
  WHERE r.id = ur.role_id AND r.server_id = OLD.server_id AND ur.user_id = OLD.user_id;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.remove_roles_of_former_member() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER members_remove_roles
  AFTER DELETE ON members
  FOR EACH ROW EXECUTE FUNCTION private.remove_roles_of_former_member();

DELETE FROM user_roles ur USING roles r
WHERE r.id = ur.role_id
  AND NOT EXISTS (SELECT 1 FROM members m WHERE m.server_id = r.server_id AND m.user_id = ur.user_id);

-- ── Spaces and their invite codes ───────────────────────────────────────────
DROP POLICY "servers_select" ON servers;
CREATE POLICY "servers_select" ON servers
  FOR SELECT TO authenticated
  USING (
    owner_id = auth.uid()
    OR visibility IN ('public', 'restricted')
    OR private.is_server_member(id, auth.uid())
  );

CREATE FUNCTION private.new_invite_code()
RETURNS TEXT
LANGUAGE sql
VOLATILE
SET search_path = ''
AS $$
  SELECT left(replace(gen_random_uuid()::text, '-', ''), 12);
$$;
REVOKE ALL ON FUNCTION private.new_invite_code() FROM PUBLIC, anon, authenticated;

CREATE TABLE space_invite_codes (
  server_id UUID PRIMARY KEY REFERENCES servers(id) ON DELETE CASCADE,
  code TEXT NOT NULL UNIQUE
);
ALTER TABLE space_invite_codes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON space_invite_codes FROM PUBLIC, anon, authenticated;
GRANT SELECT ON space_invite_codes TO authenticated;
CREATE POLICY "space_invite_codes_select" ON space_invite_codes
  FOR SELECT TO authenticated
  USING (private.is_server_member(server_id, auth.uid()));

-- Codes of public spaces stay valid; the others are replaced.
INSERT INTO space_invite_codes (server_id, code)
SELECT id, CASE WHEN visibility = 'public' AND invite_code IS NOT NULL THEN invite_code ELSE private.new_invite_code() END
FROM servers;
ALTER TABLE servers DROP COLUMN invite_code;

CREATE FUNCTION private.add_invite_code()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  INSERT INTO space_invite_codes (server_id, code) VALUES (NEW.id, private.new_invite_code());
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.add_invite_code() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER servers_add_invite_code
  AFTER INSERT ON servers
  FOR EACH ROW EXECUTE FUNCTION private.add_invite_code();

-- Without a code, people join public spaces only.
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
          AND s.visibility = 'public'
          AND NOT EXISTS (SELECT 1 FROM bans b WHERE b.server_id = s.id AND b.user_id = p_user_id)
        )
      )
  );
$$;

-- What an invitation shows before joining.
CREATE FUNCTION public.get_space_by_invite(p_code TEXT)
RETURNS TABLE (id UUID, name TEXT, description TEXT, icon_url TEXT, member_count BIGINT)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT s.id, s.name, s.description, s.icon_url, (SELECT count(*) FROM members m WHERE m.server_id = s.id)
  FROM space_invite_codes c JOIN servers s ON s.id = c.server_id
  WHERE c.code = p_code;
$$;

CREATE FUNCTION public.join_space(p_code TEXT)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v_space UUID;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'sign in to join a space' USING ERRCODE = '42501';
  END IF;
  SELECT server_id INTO v_space FROM space_invite_codes WHERE code = p_code;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'invalid invite code' USING ERRCODE = 'P0002';
  END IF;
  IF EXISTS (SELECT 1 FROM bans WHERE server_id = v_space AND user_id = auth.uid()) THEN
    RAISE EXCEPTION 'you are banned from this space' USING ERRCODE = '42501';
  END IF;
  INSERT INTO members (server_id, user_id, role) VALUES (v_space, auth.uid(), 'member')
  ON CONFLICT (server_id, user_id) DO NOTHING;
  RETURN v_space;
END;
$$;

CREATE FUNCTION public.regenerate_space_invite(p_server_id UUID)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v_code TEXT;
BEGIN
  -- The rule of servers_update: the owner, or "Manage Space".
  IF NOT EXISTS (SELECT 1 FROM servers WHERE id = p_server_id AND owner_id = auth.uid())
     AND NOT private.user_has_permission(p_server_id, auth.uid(), 1) THEN
    RAISE EXCEPTION 'changing the invite code needs "Manage Space"' USING ERRCODE = '42501';
  END IF;
  UPDATE space_invite_codes SET code = private.new_invite_code() WHERE server_id = p_server_id RETURNING code INTO v_code;
  RETURN v_code;
END;
$$;

REVOKE ALL ON FUNCTION public.get_space_by_invite(TEXT), public.join_space(TEXT), public.regenerate_space_invite(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_space_by_invite(TEXT), public.join_space(TEXT), public.regenerate_space_invite(UUID) TO authenticated, service_role;

-- ── The community's owner ───────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.bootstrap_first_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $$
DECLARE
  v_owner_role_id UUID;
  v_server_id     UUID;
BEGIN
  IF EXISTS (SELECT 1 FROM community_settings) THEN
    -- Only while the community is being set up.
    UPDATE community_settings SET owner_id = NEW.id WHERE owner_id IS NULL AND NOT setup_complete;
    RETURN NEW;
  END IF;

  -- First ever signup: seed community_settings with this user as owner
  INSERT INTO community_settings (name, description, registration_mode, rules, welcome_message, owner_id)
  VALUES ('My Community', 'Welcome to our community!', 'open', '', 'Welcome!', NEW.id)
  ON CONFLICT DO NOTHING;

  -- Assign Owner role if a server already exists (rare at first signup, but handle it)
  SELECT r.id, r.server_id INTO v_owner_role_id, v_server_id
  FROM roles r
  WHERE r.name = 'Owner' AND r.is_system = true
  LIMIT 1;

  IF v_owner_role_id IS NOT NULL THEN
    INSERT INTO user_roles (user_id, role_id)
    VALUES (NEW.id, v_owner_role_id)
    ON CONFLICT DO NOTHING;

    UPDATE members SET role = 'owner'
    WHERE server_id = v_server_id AND user_id = NEW.id;
  END IF;

  RETURN NEW;
END;
$$;
