-- Migration 065: boards (PTSPH-226)
--
-- A board is a hand-picked collection of sources on one topic, with a note on
-- each. Every board starts private. A published one can be read by everybody,
-- signed out included, so that a public site can show it.
--
-- Home space
--   Anybody may create a space and holds every permission there, so a
--   permission from just any space can't decide what the community shows in
--   public. community_settings.home_space_id names the one space whose roles
--   count; only the community owner can change it. While it is empty, nobody
--   can publish. If there is exactly one space, this migration picks it.
--
-- Permission
--   PUBLISH_BOARDS = bit 36 = 68719476736. No role preset includes it; the
--   administrator bit covers it as always.
--
-- status    private → published   publish_board()    owner of the board with the permission
--           published → private   unpublish_board()  owner of the board
--           published → hidden    hide_board()       moderators (Manage Messages)
--           hidden → published    restore_board()    moderators (Manage Messages)
--   The API can't write status, slug, owner or origin directly. Changing a
--   published board or its items needs the publish permission as well.
--
-- A published board has an introduction and at least three items, each with a
-- note. The database keeps this true after every later change, checked at the
-- end of the transaction, so an editor can replace items in one request.
--
-- Titles, introductions and notes are plain text. Links are https only.

-- ── Home space ──────────────────────────────────────────────────────────────
ALTER TABLE community_settings
  ADD COLUMN home_space_id UUID REFERENCES servers(id) ON DELETE SET NULL;

COMMENT ON COLUMN community_settings.home_space_id IS
  'The space whose roles decide what the community publishes. Set by the community owner.';

UPDATE community_settings
SET home_space_id = (SELECT id FROM servers)
WHERE (SELECT count(*) FROM servers) = 1;

-- As in 055, plus home_space_id.
CREATE OR REPLACE FUNCTION public.guard_community_settings_update()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN NEW;
  END IF;

  IF NEW.owner_id IS DISTINCT FROM OLD.owner_id THEN
    -- Only the current owner may hand ownership over. An unowned community
    -- (pre-bootstrap) may be claimed only by the caller, during setup.
    IF NOT (
      OLD.owner_id = auth.uid()
      OR (OLD.owner_id IS NULL AND NEW.owner_id = auth.uid() AND NOT OLD.setup_complete)
    ) THEN
      RAISE EXCEPTION 'only the community owner may transfer ownership' USING ERRCODE = '42501';
    END IF;
  END IF;

  IF NEW.home_space_id IS DISTINCT FROM OLD.home_space_id
     AND OLD.owner_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'only the community owner may choose the home space' USING ERRCODE = '42501';
  END IF;

  IF OLD.setup_complete AND NOT NEW.setup_complete THEN
    RAISE EXCEPTION 'setup cannot be reopened' USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

-- ── Tables ──────────────────────────────────────────────────────────────────
CREATE TABLE boards (
  id                UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  space_id          UUID        NOT NULL REFERENCES servers(id)  ON DELETE CASCADE,
  owner_id          UUID        NOT NULL DEFAULT auth.uid() REFERENCES profiles(id) ON DELETE CASCADE,
  title             TEXT        NOT NULL,
  intro             TEXT        NOT NULL DEFAULT '',
  status            TEXT        NOT NULL DEFAULT 'private',
  slug              TEXT        UNIQUE,  -- given when first published, then kept
  copied_from       UUID        REFERENCES boards(id) ON DELETE SET NULL,
  copied_from_title TEXT,                -- keeps the credit when the original is gone
  discussion_id     UUID        REFERENCES forum_posts(id) ON DELETE SET NULL,  -- see discuss_board()
  published_at      TIMESTAMPTZ,         -- first publication
  created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at        TIMESTAMPTZ NOT NULL DEFAULT now(),  -- items included

  CONSTRAINT boards_title_length CHECK (char_length(title) <= 120 AND btrim(title) <> ''),
  CONSTRAINT boards_intro_length CHECK (char_length(intro) <= 4000),
  CONSTRAINT boards_status       CHECK (status IN ('private', 'published', 'hidden')),
  CONSTRAINT boards_slug_format  CHECK (char_length(slug) BETWEEN 3 AND 80 AND slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'
                                        AND slug <> 'new'),  -- /boards/new is a page
  CONSTRAINT boards_published_complete CHECK (
    status <> 'published' OR (btrim(intro) <> '' AND slug IS NOT NULL AND published_at IS NOT NULL)
  )
);

CREATE INDEX idx_boards_owner       ON boards (owner_id);
CREATE INDEX idx_boards_space       ON boards (space_id);
CREATE INDEX idx_boards_copied_from ON boards (copied_from);
CREATE INDEX idx_boards_discussion  ON boards (discussion_id);
CREATE INDEX idx_boards_published   ON boards (published_at DESC) WHERE status = 'published';

CREATE TABLE board_items (
  id         UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  board_id   UUID        NOT NULL REFERENCES boards(id) ON DELETE CASCADE,
  url        TEXT        NOT NULL,
  title      TEXT        NOT NULL,
  note       TEXT        NOT NULL DEFAULT '',
  section    TEXT,                          -- heading; sections appear in the order of their first item
  position   INTEGER     NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

  -- https, a plain host name (no user:password@), no spaces, quotes or brackets
  CONSTRAINT board_items_url CHECK (
    char_length(url) <= 2048
    AND url ~ '^https://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?([/?#][^[:space:][:cntrl:]"<>\\`]*)?$'
  ),
  CONSTRAINT board_items_title_length   CHECK (char_length(title) <= 200 AND btrim(title) <> ''),
  CONSTRAINT board_items_note_length    CHECK (char_length(note) <= 2000),
  CONSTRAINT board_items_section_length CHECK (char_length(section) <= 100 AND btrim(section) <> '')
);

CREATE INDEX idx_board_items_board ON board_items (board_id, position);

-- ── Who may do what ─────────────────────────────────────────────────────────
-- Both need membership of the space and the permission there.
CREATE FUNCTION private.can_publish_boards(p_space_id UUID, p_user_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (SELECT 1 FROM community_settings WHERE home_space_id = p_space_id)
     AND private.is_server_member(p_space_id, p_user_id)
     AND private.user_has_permission(p_space_id, p_user_id, 68719476736);  -- PUBLISH_BOARDS
$$;

CREATE FUNCTION private.can_moderate_boards(p_space_id UUID, p_user_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT private.is_server_member(p_space_id, p_user_id)
     AND private.user_has_permission(p_space_id, p_user_id, 1048576);  -- MANAGE_MESSAGES
$$;

GRANT EXECUTE ON FUNCTION private.can_publish_boards(UUID, UUID)  TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.can_moderate_boards(UUID, UUID) TO authenticated, service_role;

ALTER TABLE boards      ENABLE ROW LEVEL SECURITY;
ALTER TABLE board_items ENABLE ROW LEVEL SECURITY;

-- Columns that aren't listed here can't be written through the API.
REVOKE ALL ON boards, board_items FROM PUBLIC, anon, authenticated;
GRANT SELECT ON boards, board_items TO anon, authenticated;
GRANT INSERT (space_id, title, intro), UPDATE (title, intro), DELETE ON boards TO authenticated;
GRANT INSERT (id, board_id, url, title, note, section, position),
      UPDATE (id, board_id, url, title, note, section, position), DELETE ON board_items TO authenticated;

CREATE POLICY "boards_select_published" ON boards
  FOR SELECT TO anon, authenticated USING (status = 'published');
CREATE POLICY "boards_select_own" ON boards
  FOR SELECT TO authenticated USING (owner_id = auth.uid());
CREATE POLICY "boards_select_hidden_mod" ON boards
  FOR SELECT TO authenticated USING (status = 'hidden' AND private.can_moderate_boards(space_id, auth.uid()));

CREATE POLICY "boards_insert" ON boards
  FOR INSERT TO authenticated
  WITH CHECK (owner_id = auth.uid() AND private.is_server_member(space_id, auth.uid()));
CREATE POLICY "boards_update" ON boards
  FOR UPDATE TO authenticated
  USING (owner_id = auth.uid() AND (status <> 'published' OR private.can_publish_boards(space_id, auth.uid())));
CREATE POLICY "boards_delete" ON boards
  FOR DELETE TO authenticated USING (owner_id = auth.uid());

-- Items are visible with their board: the subquery applies the rules above.
CREATE POLICY "board_items_select" ON board_items
  FOR SELECT TO anon, authenticated
  USING (EXISTS (SELECT 1 FROM boards b WHERE b.id = board_id));
CREATE POLICY "board_items_insert" ON board_items
  FOR INSERT TO authenticated
  WITH CHECK (EXISTS (SELECT 1 FROM boards b WHERE b.id = board_id AND b.owner_id = auth.uid()
    AND (b.status <> 'published' OR private.can_publish_boards(b.space_id, auth.uid()))));
CREATE POLICY "board_items_update" ON board_items
  FOR UPDATE TO authenticated
  USING (EXISTS (SELECT 1 FROM boards b WHERE b.id = board_id AND b.owner_id = auth.uid()
    AND (b.status <> 'published' OR private.can_publish_boards(b.space_id, auth.uid()))));
CREATE POLICY "board_items_delete" ON board_items
  FOR DELETE TO authenticated
  USING (EXISTS (SELECT 1 FROM boards b WHERE b.id = board_id AND b.owner_id = auth.uid()
    AND (b.status <> 'published' OR private.can_publish_boards(b.space_id, auth.uid()))));

-- ── What a published board needs ────────────────────────────────────────────
CREATE FUNCTION private.require_publishable_board(p_board_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF (SELECT count(*) FROM board_items WHERE board_id = p_board_id) < 3 THEN
    RAISE EXCEPTION 'a published board needs at least three sources' USING ERRCODE = '23514';
  END IF;
  IF EXISTS (SELECT 1 FROM board_items WHERE board_id = p_board_id AND btrim(note) = '') THEN
    RAISE EXCEPTION 'a published board needs a note on every source' USING ERRCODE = '23514';
  END IF;
END;
$$;

CREATE FUNCTION private.set_board_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

CREATE TRIGGER boards_set_updated_at
  BEFORE UPDATE ON boards
  FOR EACH ROW EXECUTE FUNCTION private.set_board_updated_at();

-- Runs at the end of the transaction. Touching the board also locks it, so a
-- concurrent publish_board() and item change see each other's result.
CREATE FUNCTION private.check_board_after_item_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_board  UUID;
  v_status TEXT;
BEGIN
  FOR v_board IN
    SELECT DISTINCT b FROM unnest(ARRAY[
      CASE WHEN TG_OP <> 'INSERT' THEN OLD.board_id END,
      CASE WHEN TG_OP <> 'DELETE' THEN NEW.board_id END
    ]) AS b WHERE b IS NOT NULL ORDER BY b
  LOOP
    UPDATE boards SET updated_at = now() WHERE id = v_board RETURNING status INTO v_status;
    CONTINUE WHEN NOT FOUND;  -- the board itself was deleted
    IF (SELECT count(*) FROM board_items WHERE board_id = v_board) > 200 THEN
      RAISE EXCEPTION 'a board holds at most 200 sources' USING ERRCODE = '23514';
    END IF;
    IF v_status = 'published' THEN
      PERFORM private.require_publishable_board(v_board);
    END IF;
  END LOOP;
  RETURN NULL;
END;
$$;

CREATE CONSTRAINT TRIGGER board_items_check_board
  AFTER INSERT OR UPDATE OR DELETE ON board_items
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION private.check_board_after_item_change();

-- ── Publishing, hiding, copying ─────────────────────────────────────────────
-- p_slug is the last part of the public address. It is needed the first time
-- only; after that the board keeps its address.
CREATE FUNCTION public.publish_board(p_board_id UUID, p_slug TEXT DEFAULT NULL)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v boards;
BEGIN
  SELECT * INTO v FROM boards WHERE id = p_board_id AND owner_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'board not found' USING ERRCODE = 'P0002';
  END IF;
  IF NOT private.can_publish_boards(v.space_id, auth.uid()) THEN
    RAISE EXCEPTION 'publishing boards needs the permission in the home space' USING ERRCODE = '42501';
  END IF;
  IF v.status <> 'private' THEN
    RAISE EXCEPTION 'only a private board can be published' USING ERRCODE = '22023';
  END IF;
  IF v.slug IS NOT NULL AND p_slug IS NOT NULL AND p_slug <> v.slug THEN
    RAISE EXCEPTION 'a board keeps its first address' USING ERRCODE = '22023';
  END IF;
  IF v.slug IS NULL AND p_slug IS NULL THEN
    RAISE EXCEPTION 'a board needs an address to be published' USING ERRCODE = '22023';
  END IF;
  PERFORM private.require_publishable_board(p_board_id);

  UPDATE boards
  SET status = 'published', slug = coalesce(slug, p_slug), published_at = coalesce(published_at, now())
  WHERE id = p_board_id RETURNING * INTO v;
  RETURN v.slug;
END;
$$;

CREATE FUNCTION public.unpublish_board(p_board_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  UPDATE boards SET status = 'private'
  WHERE id = p_board_id AND owner_id = auth.uid() AND status = 'published';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'board not found' USING ERRCODE = 'P0002';
  END IF;
END;
$$;

CREATE FUNCTION public.hide_board(p_board_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v boards;
BEGIN
  UPDATE boards SET status = 'hidden'
  WHERE id = p_board_id AND status = 'published' AND private.can_moderate_boards(space_id, auth.uid())
  RETURNING * INTO v;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'board not found' USING ERRCODE = 'P0002';
  END IF;
  INSERT INTO audit_log (server_id, actor_id, action, target_type, target_id, details)
  VALUES (v.space_id, auth.uid(), 'board.hide', 'board', v.id::text, jsonb_build_object('name', v.title));
END;
$$;

CREATE FUNCTION public.restore_board(p_board_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v boards;
BEGIN
  UPDATE boards SET status = 'published'
  WHERE id = p_board_id AND status = 'hidden' AND private.can_moderate_boards(space_id, auth.uid())
  RETURNING * INTO v;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'board not found' USING ERRCODE = 'P0002';
  END IF;
  -- The owner may have changed it while it was hidden.
  PERFORM private.require_publishable_board(p_board_id);
  INSERT INTO audit_log (server_id, actor_id, action, target_type, target_id, details)
  VALUES (v.space_id, auth.uid(), 'board.restore', 'board', v.id::text, jsonb_build_object('name', v.title));
END;
$$;

-- Any signed-in user, member of the space or not. The copy is private and
-- doesn't follow later changes of the original.
CREATE FUNCTION public.copy_board(p_board_id UUID)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v_new UUID;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'sign in to copy a board' USING ERRCODE = '42501';
  END IF;
  INSERT INTO boards (space_id, owner_id, title, intro, copied_from, copied_from_title)
  SELECT space_id, auth.uid(), title, intro, id, title FROM boards
  WHERE id = p_board_id AND status = 'published'
  RETURNING id INTO v_new;
  IF v_new IS NULL THEN
    RAISE EXCEPTION 'board not found' USING ERRCODE = 'P0002';
  END IF;
  INSERT INTO board_items (board_id, url, title, note, section, position)
  SELECT v_new, url, title, note, section, position FROM board_items WHERE board_id = p_board_id;
  RETURN v_new;
END;
$$;

-- The forum thread about a published board, in the board's space. The first
-- member who asks for it starts it, with their own opening text; if it was
-- deleted, the next one starts a new one.
CREATE FUNCTION public.discuss_board(p_board_id UUID, p_body TEXT DEFAULT NULL)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v boards; v_post UUID;
BEGIN
  SELECT * INTO v FROM boards WHERE id = p_board_id AND status = 'published' FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'board not found' USING ERRCODE = 'P0002';
  END IF;
  IF NOT private.is_server_member(v.space_id, auth.uid()) THEN
    RAISE EXCEPTION 'join the space to discuss its boards' USING ERRCODE = '42501';
  END IF;
  SELECT id INTO v_post FROM forum_posts WHERE id = v.discussion_id AND NOT is_deleted;
  IF v_post IS NULL THEN
    INSERT INTO forum_posts (space_id, type, title, body, created_by)
    VALUES (v.space_id, 'thread', v.title, left(p_body, 4000), auth.uid())
    RETURNING id INTO v_post;
    UPDATE boards SET discussion_id = v_post WHERE id = p_board_id;
  END IF;
  RETURN v_post;
END;
$$;

GRANT EXECUTE ON FUNCTION public.publish_board(UUID, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unpublish_board(UUID)     TO authenticated;
GRANT EXECUTE ON FUNCTION public.hide_board(UUID)          TO authenticated;
GRANT EXECUTE ON FUNCTION public.restore_board(UUID)       TO authenticated;
GRANT EXECUTE ON FUNCTION public.copy_board(UUID)          TO authenticated;
GRANT EXECUTE ON FUNCTION public.discuss_board(UUID, TEXT) TO authenticated;

-- ── Reports ─────────────────────────────────────────────────────────────────
-- reported_id is the board's id and server_id its space.
ALTER TABLE reports DROP CONSTRAINT reports_reported_type_check;
ALTER TABLE reports ADD CONSTRAINT reports_reported_type_check
  CHECK (reported_type IN ('message', 'user', 'board'));
