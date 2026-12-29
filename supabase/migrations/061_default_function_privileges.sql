-- Migration 061: new functions start without API access (PTSPH-221)
--
-- Until now a new function in public was executable by anon and authenticated
-- unless its migration revoked that by name. From here on it is the other way
-- round: a new function is executable by its owner (and, in public, by
-- service_role), and the migration that creates it grants the roles that call
-- it:
--
--   GRANT EXECUTE ON FUNCTION public.my_rpc(UUID) TO authenticated;
--
-- Two statements are needed. PUBLIC's EXECUTE is a built-in default that can
-- only be revoked for all schemas at once; the grants to anon and authenticated
-- are defaults of schema public.
--
-- - Existing functions keep their grants, also through CREATE OR REPLACE.
--   DROP + CREATE starts from the new defaults.
-- - A helper that a policy, a CHECK constraint or a column default calls needs
--   EXECUTE for the querying role, also in schema private. Trigger functions
--   need no grant: Postgres does not check EXECUTE when a trigger fires.
-- - Schema extensions keeps the built-in default, so extension functions stay
--   usable.
-- - This covers functions created by postgres (migrations, the SQL editor).
--   Table and sequence defaults are unchanged.
--
-- Idempotent.

ALTER DEFAULT PRIVILEGES FOR ROLE postgres
  REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE EXECUTE ON FUNCTIONS FROM anon, authenticated;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA extensions
  GRANT EXECUTE ON FUNCTIONS TO PUBLIC;
