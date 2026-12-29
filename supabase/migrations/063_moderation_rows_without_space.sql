-- Migration 063: reports and audit log entries without a space (PTSPH-225)
--
-- Deleting a space keeps its reports and audit log entries and clears their
-- server_id. These rows now belong to the community owner, who can read them
-- and handle the reports. Rows of an existing space are unchanged: reports need
-- "Manage Messages" and the audit log "View Audit Log" in that space, and
-- reporters still see their own reports.
--
-- Idempotent.

CREATE OR REPLACE FUNCTION private.is_community_owner(p_user_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (SELECT 1 FROM community_settings WHERE owner_id = p_user_id);
$$;

REVOKE ALL ON FUNCTION private.is_community_owner(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.is_community_owner(UUID) TO authenticated, service_role;

DROP POLICY IF EXISTS "reports_select_mod" ON reports;
CREATE POLICY "reports_select_mod" ON reports
  FOR SELECT TO authenticated
  USING (
    CASE WHEN server_id IS NULL
      THEN private.is_community_owner(auth.uid())
      ELSE private.user_has_permission(server_id, auth.uid(), 1048576)  -- MANAGE_MESSAGES
    END
  );

DROP POLICY IF EXISTS "reports_update" ON reports;
CREATE POLICY "reports_update" ON reports
  FOR UPDATE TO authenticated
  USING (
    CASE WHEN server_id IS NULL
      THEN private.is_community_owner(auth.uid())
      ELSE private.user_has_permission(server_id, auth.uid(), 1048576)  -- MANAGE_MESSAGES
    END
  );

DROP POLICY IF EXISTS "audit_log_select" ON audit_log;
CREATE POLICY "audit_log_select" ON audit_log
  FOR SELECT TO authenticated
  USING (
    CASE WHEN server_id IS NULL
      THEN private.is_community_owner(auth.uid())
      ELSE private.user_has_permission(server_id, auth.uid(), 8)  -- VIEW_AUDIT_LOG
    END
  );
