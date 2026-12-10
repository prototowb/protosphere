-- Migration 057: function grants and search_path (PTSPH-216)
--
-- Pins search_path on every function in this list, and narrows EXECUTE to
-- the roles that call each function:
--
--   1. Trigger functions are not RPCs: they lose API EXECUTE (PUBLIC, anon,
--      authenticated). Postgres does not check EXECUTE when a trigger fires,
--      so the triggers keep working. handle_new_user (a trigger on
--      auth.users) keeps an explicit grant for supabase_auth_admin.
--   2. RLS helpers called from policies that apply to every role keep their
--      grants: Postgres checks EXECUTE as the querying role when it
--      evaluates a policy. Only search_path changes.
--      is_registration_moderator is used only by authenticated policies and
--      by the profiles guard trigger, so it keeps authenticated.
--   3. RPCs keep the roles the app calls them with. use_community_invite is
--      called only with a session: authenticated. get_connectable_integrations
--      and get_public_user_integrations can be called before the session has
--      loaded (a page that renders while auth is still starting): grants
--      unchanged. The nightly cleanup keeps service_role only.
--   4. get_member_role has no caller: service_role only.
--
-- service_role keeps EXECUTE everywhere it had it. Bodies, volatility,
-- SECURITY DEFINER and the other function settings (row_security) are
-- unchanged.
--
-- search_path: `public, pg_temp` where a body uses unqualified public names;
-- '' where it uses none.
--
-- Idempotent: ALTER FUNCTION ... SET, REVOKE and GRANT can run repeatedly.

-- ── 1. Trigger functions ────────────────────────────────────────────────────
ALTER FUNCTION public.auto_join_dm_creator()              SET search_path = public, pg_temp;
ALTER FUNCTION public.auto_self_vote_on_comment()         SET search_path = public, pg_temp;
ALTER FUNCTION public.bootstrap_first_user()              SET search_path = public, pg_temp;
ALTER FUNCTION public.handle_new_user()                   SET search_path = public, pg_temp;
ALTER FUNCTION public.subtract_meta_on_comment_delete()   SET search_path = public, pg_temp;
ALTER FUNCTION public.subtract_meta_on_post_delete()      SET search_path = public, pg_temp;
ALTER FUNCTION public.update_author_meta_points()         SET search_path = public, pg_temp;
ALTER FUNCTION public.update_author_meta_points_comment() SET search_path = public, pg_temp;
ALTER FUNCTION public.update_forum_comment_vote_score()   SET search_path = public, pg_temp;
ALTER FUNCTION public.update_forum_post_vote_score()      SET search_path = public, pg_temp;
ALTER FUNCTION public.set_forum_post_updated_at()         SET search_path = '';

REVOKE ALL ON FUNCTION
  public.auto_join_dm_creator(),
  public.auto_self_vote_on_comment(),
  public.bootstrap_first_user(),
  public.handle_new_user(),
  public.subtract_meta_on_comment_delete(),
  public.subtract_meta_on_post_delete(),
  public.update_author_meta_points(),
  public.update_author_meta_points_comment(),
  public.update_forum_comment_vote_score(),
  public.update_forum_post_vote_score(),
  public.set_forum_post_updated_at()
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.handle_new_user() TO supabase_auth_admin;

-- ── 2. RLS helpers ──────────────────────────────────────────────────────────
-- Policies for every role (PUBLIC) call these: grants unchanged.
ALTER FUNCTION public.is_server_member(UUID, UUID)                SET search_path = public, pg_temp;
ALTER FUNCTION public.has_role_or_above(UUID, UUID, TEXT)         SET search_path = public, pg_temp;
ALTER FUNCTION public.is_dm_member(UUID, UUID)                    SET search_path = public, pg_temp;
ALTER FUNCTION public.user_has_permission(UUID, UUID, BIGINT)     SET search_path = public, pg_temp;

-- Used by authenticated policies on profiles and by guard_profile_update.
ALTER FUNCTION public.is_registration_moderator(UUID) SET search_path = public, pg_temp;
REVOKE ALL ON FUNCTION public.is_registration_moderator(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_registration_moderator(UUID) TO authenticated, service_role;

-- ── 3. RPCs ─────────────────────────────────────────────────────────────────
-- Grants unchanged (see 3. above).
ALTER FUNCTION public.get_connectable_integrations(UUID)  SET search_path = public, pg_temp;
ALTER FUNCTION public.get_public_user_integrations(UUID)  SET search_path = public, pg_temp;

-- Called by JoinCommunityPage / RegisterPage once signed in.
ALTER FUNCTION public.use_community_invite(TEXT) SET search_path = public, pg_temp;
REVOKE ALL ON FUNCTION public.use_community_invite(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.use_community_invite(TEXT) TO authenticated, service_role;

-- Called by the scheduled cleanup workflow with the service key.
ALTER FUNCTION public.cleanup_expired_messages() SET search_path = public, pg_temp;
REVOKE ALL ON FUNCTION public.cleanup_expired_messages() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cleanup_expired_messages() TO service_role;

-- ── 4. No caller ────────────────────────────────────────────────────────────
ALTER FUNCTION public.get_member_role(UUID, UUID) SET search_path = public, pg_temp;
REVOKE ALL ON FUNCTION public.get_member_role(UUID, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_member_role(UUID, UUID) TO service_role;
