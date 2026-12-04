-- Migration 056: sign in to apps with Protosphere (PTSPH-213)
--
-- An instance can act as an OAuth 2.1 sign-in provider (Supabase Auth's OAuth
-- server, consent page at /oauth/consent). The instance admin links each
-- registered OAuth client to an integration and decides whether that app is
-- trusted: a trusted app signs users in without a consent prompt.
--
--   * integrations.oauth_client_id  the Supabase OAuth client id (Authentication
--                                   → OAuth Apps), at most one integration each
--   * integrations.oauth_trusted    sign in without a prompt (default off)
--
-- Writes stay with the existing "Community owner can manage integrations"
-- policy (054); the new columns are not exposed by get_connectable_integrations.
-- The consent page reads trust through get_oauth_client_trust() below.
--
-- Additive and idempotent: nothing existing changes behaviour.

ALTER TABLE integrations
  ADD COLUMN IF NOT EXISTS oauth_client_id TEXT UNIQUE,
  ADD COLUMN IF NOT EXISTS oauth_trusted   BOOLEAN NOT NULL DEFAULT false;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'integrations_oauth_client_id_not_blank') THEN
    ALTER TABLE integrations
      ADD CONSTRAINT integrations_oauth_client_id_not_blank
      CHECK (oauth_client_id IS NULL OR btrim(oauth_client_id) <> '');
  END IF;
END $$;

-- Consent-page lookup: is this OAuth client a trusted app on this instance?
-- Always returns exactly one row. Only an enabled integration counts: an
-- unknown client or a disabled integration gives (false, NULL).
CREATE OR REPLACE FUNCTION public.get_oauth_client_trust(p_client_id TEXT)
RETURNS TABLE (trusted BOOLEAN, name TEXT)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(i.oauth_trusted, false), i.name
  FROM (SELECT 1) AS one
  LEFT JOIN integrations i
    ON i.enabled
   AND p_client_id IS NOT NULL
   AND i.oauth_client_id = p_client_id;
$$;

REVOKE ALL ON FUNCTION public.get_oauth_client_trust(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_oauth_client_trust(TEXT) TO authenticated;
