-- Migration 069: what a profile shows without an account (PTSPH-231)
--
-- Signed out: username, display name and picture (and the id, which joins need).
-- That is what the public site shows with a board. Everything else on a profile
-- is for people with an account; nothing changes for them.
--
-- A new column of profiles is closed to signed-out visitors unless the migration
-- that adds it grants it to anon.
--
-- Idempotent.

REVOKE SELECT ON profiles FROM PUBLIC, anon;
GRANT SELECT (id, username, display_name, avatar_url) ON profiles TO anon;
