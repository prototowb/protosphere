-- Migration 060: message retention runs in the database (PTSPH-223)
--
-- Schedules cleanup_expired_messages() (039) with pg_cron, every night at
-- 02:00 UTC. It replaces the GitHub Actions workflow cleanup.yml, so the job
-- needs no service key outside the project.
--
-- The function now also keeps every message that a forum post was made from,
-- whatever its expires_at says: the post displays that message. Its settings and
-- grants, and the retention periods (3 days for channel messages, 6 months for
-- DMs), are unchanged.
--
-- The job runs as the role that applies this migration (postgres), which owns
-- the function. The API roles have no access to schema cron.
--
-- Every run is recorded in cron.job_run_details:
--
--   SELECT start_time, status, return_message FROM cron.job_run_details
--   ORDER BY start_time DESC LIMIT 7;
--
-- Idempotent: cron.schedule() with a job name updates the existing job, and
-- CREATE OR REPLACE keeps the function's grants.

CREATE OR REPLACE FUNCTION public.cleanup_expired_messages()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
SET row_security = off
AS $$
DECLARE
  v_messages_deleted  INT;
  v_dm_deleted        INT;
BEGIN
  DELETE FROM messages m
  WHERE m.expires_at IS NOT NULL AND m.expires_at <= NOW()
    AND NOT EXISTS (SELECT 1 FROM forum_posts f WHERE f.source_message_id = m.id);
  GET DIAGNOSTICS v_messages_deleted = ROW_COUNT;

  DELETE FROM direct_messages
  WHERE expires_at IS NOT NULL AND expires_at <= NOW();
  GET DIAGNOSTICS v_dm_deleted = ROW_COUNT;

  RETURN jsonb_build_object(
    'messages_deleted', v_messages_deleted,
    'dm_messages_deleted', v_dm_deleted,
    'ran_at', NOW()
  );
END;
$$;

CREATE EXTENSION IF NOT EXISTS pg_cron WITH SCHEMA pg_catalog;

SELECT cron.schedule(
  'cleanup-expired-messages',
  '0 2 * * *',
  'SELECT public.cleanup_expired_messages()'
);
