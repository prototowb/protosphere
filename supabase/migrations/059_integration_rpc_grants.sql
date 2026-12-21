-- Migration 059: integration RPCs for signed-in callers only (PTSPH-219)
--
-- 057 kept anon EXECUTE on get_connectable_integrations and
-- get_public_user_integrations because a page could call them before the
-- session had loaded. Since PTSPH-217 the router waits for the initial auth
-- state, and every caller sits on a route that needs a session (Settings,
-- a space, a member profile, the member directory). Both functions are now
-- EXECUTE for authenticated and service_role only.
--
-- Bodies, return types, volatility, SECURITY DEFINER and the other settings
-- (search_path, row_security) are unchanged. Idempotent.

REVOKE ALL ON FUNCTION public.get_connectable_integrations(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_connectable_integrations(UUID) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.get_public_user_integrations(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_public_user_integrations(UUID) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
