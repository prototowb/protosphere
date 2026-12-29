-- Migration 064: community settings, registrations and space ownership belong
-- to their owners (PTSPH-227)
--
--   community settings, account_status   the community owner
--   servers.owner_id                     the owner of the space
--
-- Roles belong to one space and don't count for the community as a whole. The
-- setup wizard is unchanged: until setup_complete is set, community settings
-- can be edited by the first users.
--
-- Everything else in servers is still edited with "Manage Space".
--
-- Idempotent.

-- CREATE OR REPLACE keeps the grants. Used by the profiles policy
-- "registration moderators can update account_status" and by
-- guard_profile_update().
CREATE OR REPLACE FUNCTION private.is_registration_moderator(p_user_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (SELECT 1 FROM community_settings WHERE owner_id = p_user_id);
$$;

DROP POLICY IF EXISTS "community_settings_update" ON community_settings;
CREATE POLICY "community_settings_update" ON community_settings
  FOR UPDATE TO authenticated
  USING (NOT setup_complete OR owner_id = auth.uid())
  WITH CHECK (true);  -- owner_id and setup_complete: guard_community_settings_update()

CREATE OR REPLACE FUNCTION public.guard_server_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF current_user IN ('authenticated', 'anon')
     AND NEW.owner_id IS DISTINCT FROM OLD.owner_id
     AND OLD.owner_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'only the owner of a space may hand it over' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS guard_server_update ON servers;
CREATE TRIGGER guard_server_update
  BEFORE UPDATE ON servers
  FOR EACH ROW EXECUTE FUNCTION public.guard_server_update();
