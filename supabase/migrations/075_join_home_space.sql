-- Migration 075: new accounts join the home space (PTSPH-238)
--
--   Somebody who creates an account becomes a member of the community's home
--   space (community_settings.home_space_id) and gets its roles for new
--   members (074). Only if that space is public, so that they could join it
--   themselves anyway, and only while registration is open to everybody.
--   Whoever leaves the space stays out. Existing accounts are left alone.
--
-- Can be applied before or after deploying the app.
--
-- Idempotent.

CREATE OR REPLACE FUNCTION private.join_home_space()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $$
BEGIN
  INSERT INTO members (server_id, user_id, role)
  SELECT s.id, NEW.id, 'member'
  FROM community_settings c JOIN servers s ON s.id = c.home_space_id
  WHERE s.visibility = 'public' AND c.registration_mode = 'open'
  ON CONFLICT (server_id, user_id) DO NOTHING;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.join_home_space() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS profiles_join_home_space ON profiles;
CREATE TRIGGER profiles_join_home_space
  AFTER INSERT ON profiles
  FOR EACH ROW EXECUTE FUNCTION private.join_home_space();
