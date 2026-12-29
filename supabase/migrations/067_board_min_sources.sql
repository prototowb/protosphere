-- Migration 067: a published board needs two sources instead of three
-- (PTSPH-229)
--
-- Everything else about publishing stays as in 065. Checked by
-- supabase/tests/065_boards.sql.
--
-- Idempotent.

CREATE OR REPLACE FUNCTION private.require_publishable_board(p_board_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF (SELECT count(*) FROM board_items WHERE board_id = p_board_id) < 2 THEN
    RAISE EXCEPTION 'a published board needs at least two sources' USING ERRCODE = '23514';
  END IF;
  IF EXISTS (SELECT 1 FROM board_items WHERE board_id = p_board_id AND btrim(note) = '') THEN
    RAISE EXCEPTION 'a published board needs a note on every source' USING ERRCODE = '23514';
  END IF;
END;
$$;
