-- Migration 058: RLS helper functions move to schema private (PTSPH-218)
--
-- is_server_member, has_role_or_above, is_dm_member, user_has_permission and
-- is_registration_moderator are building blocks for RLS policies, not part of
-- the app's API. They move from public (served by the Data API) to a new
-- schema, private, which the Data API does not serve.
--
--   * Policies refer to functions by OID, so the 44 policies that call these
--     helpers keep working unchanged; they now display as private.*.
--   * EXECUTE grants are unchanged: Postgres checks EXECUTE as the querying
--     role when it evaluates a policy.
--   * USAGE on private: authenticated, because guard_profile_update (SECURITY
--     INVOKER) resolves private.is_registration_moderator by name at run
--     time; service_role. Policies themselves don't need USAGE.
--   * New policies must call the helpers schema-qualified, e.g.
--     private.is_server_member(server_id, auth.uid()).
--   * private must never be added to the API's exposed schemas.
--
-- Signatures, bodies, volatility, SECURITY DEFINER, owner and search_path of
-- the helpers are unchanged. guard_profile_update keeps its body except for
-- the helper's schema.
--
-- Idempotent: each move runs only while the function is still in public.

-- ── 1. Schema ───────────────────────────────────────────────────────────────
CREATE SCHEMA IF NOT EXISTS private;
REVOKE ALL ON SCHEMA private FROM PUBLIC;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;

-- ── 2. Move the helpers ─────────────────────────────────────────────────────
DO $$
BEGIN
  IF to_regprocedure('public.is_server_member(uuid, uuid)') IS NOT NULL THEN
    ALTER FUNCTION public.is_server_member(UUID, UUID) SET SCHEMA private;
  END IF;
  IF to_regprocedure('public.has_role_or_above(uuid, uuid, text)') IS NOT NULL THEN
    ALTER FUNCTION public.has_role_or_above(UUID, UUID, TEXT) SET SCHEMA private;
  END IF;
  IF to_regprocedure('public.is_dm_member(uuid, uuid)') IS NOT NULL THEN
    ALTER FUNCTION public.is_dm_member(UUID, UUID) SET SCHEMA private;
  END IF;
  IF to_regprocedure('public.user_has_permission(uuid, uuid, bigint)') IS NOT NULL THEN
    ALTER FUNCTION public.user_has_permission(UUID, UUID, BIGINT) SET SCHEMA private;
  END IF;
  IF to_regprocedure('public.is_registration_moderator(uuid)') IS NOT NULL THEN
    ALTER FUNCTION public.is_registration_moderator(UUID) SET SCHEMA private;
  END IF;
END $$;

-- ── 3. Grants, as they are today ────────────────────────────────────────────
-- Restated so the end state is explicit. Policies for every role call the
-- first four; is_registration_moderator is used only by authenticated
-- policies and by guard_profile_update (see 057).
GRANT EXECUTE ON FUNCTION
  private.is_server_member(UUID, UUID),
  private.has_role_or_above(UUID, UUID, TEXT),
  private.is_dm_member(UUID, UUID),
  private.user_has_permission(UUID, UUID, BIGINT)
TO anon, authenticated, service_role;

REVOKE ALL ON FUNCTION private.is_registration_moderator(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.is_registration_moderator(UUID) TO authenticated, service_role;

-- ── 4. guard_profile_update (055) ───────────────────────────────────────────
-- Body unchanged except the helper's schema. CREATE OR REPLACE keeps the
-- owner and grants; SET search_path is restated because it replaces the
-- function's settings.
CREATE OR REPLACE FUNCTION public.guard_profile_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN NEW;
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id THEN
    RAISE EXCEPTION 'profiles.id is immutable' USING ERRCODE = '42501';
  END IF;

  IF NEW.meta_points IS DISTINCT FROM OLD.meta_points THEN
    RAISE EXCEPTION 'profiles.meta_points is maintained by the server' USING ERRCODE = '42501';
  END IF;

  IF NEW.account_status IS DISTINCT FROM OLD.account_status THEN
    IF NOT private.is_registration_moderator(auth.uid()) THEN
      RAISE EXCEPTION 'only registration moderators may change account_status' USING ERRCODE = '42501';
    END IF;
    IF EXISTS (SELECT 1 FROM community_settings WHERE owner_id = OLD.id) THEN
      RAISE EXCEPTION 'the community owner''s account_status cannot be changed' USING ERRCODE = '42501';
    END IF;
  END IF;

  -- On someone else's row, nothing but account_status may change.
  IF OLD.id IS DISTINCT FROM auth.uid() THEN
    IF (to_jsonb(NEW) - 'account_status' - 'updated_at')
       IS DISTINCT FROM (to_jsonb(OLD) - 'account_status' - 'updated_at') THEN
      RAISE EXCEPTION 'only account_status may be changed on another user''s profile' USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- ── 5. Refresh the Data API's schema cache ──────────────────────────────────
NOTIFY pgrst, 'reload schema';
