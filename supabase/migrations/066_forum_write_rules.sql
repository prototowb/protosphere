-- Migration 066: the write rules of the forum state membership and columns
-- (PTSPH-228)
--
-- Reading the forum needs membership in its space. The same now holds for
-- writing: a post, a comment, a vote or a reaction belongs to a space the user
-- is a member of, also after an update.
--
-- Posts and comments keep their author, their place and their score: users
-- write only the columns listed here. Votes keep table-wide UPDATE, because an
-- upsert names every column; their policies check the new row instead.
--
-- The rules for reading and deleting are unchanged. Triggers and SECURITY
-- DEFINER functions (vote scores, discuss_board) are not affected.
--
-- Idempotent.

-- ── Posts ───────────────────────────────────────────────────────────────────
DROP POLICY IF EXISTS "forum_posts_insert" ON forum_posts;
CREATE POLICY "forum_posts_insert" ON forum_posts
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = created_by AND private.is_server_member(space_id, auth.uid()));

DROP POLICY IF EXISTS "forum_posts_update" ON forum_posts;
CREATE POLICY "forum_posts_update" ON forum_posts
  FOR UPDATE TO authenticated
  USING ((auth.uid() = created_by OR auth.uid() = marked_by) AND private.is_server_member(space_id, auth.uid()))
  WITH CHECK ((auth.uid() = created_by OR auth.uid() = marked_by) AND private.is_server_member(space_id, auth.uid()));

REVOKE INSERT, UPDATE ON forum_posts FROM PUBLIC, anon, authenticated;
GRANT INSERT (space_id, type, title, body, content, created_by, source_message_id) ON forum_posts TO authenticated;
GRANT UPDATE (title, body, content, updated_by, is_deleted) ON forum_posts TO authenticated;

-- ── Comments ────────────────────────────────────────────────────────────────
DROP POLICY IF EXISTS "forum_comments_insert" ON forum_comments;
CREATE POLICY "forum_comments_insert" ON forum_comments
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = author_id AND EXISTS (
    SELECT 1 FROM forum_posts p
    WHERE p.id = forum_comments.post_id AND private.is_server_member(p.space_id, auth.uid())
  ));

DROP POLICY IF EXISTS "forum_comments_update" ON forum_comments;
CREATE POLICY "forum_comments_update" ON forum_comments
  FOR UPDATE TO authenticated
  USING (auth.uid() = author_id AND EXISTS (
    SELECT 1 FROM forum_posts p
    WHERE p.id = forum_comments.post_id AND private.is_server_member(p.space_id, auth.uid())
  ))
  WITH CHECK (auth.uid() = author_id AND EXISTS (
    SELECT 1 FROM forum_posts p
    WHERE p.id = forum_comments.post_id AND private.is_server_member(p.space_id, auth.uid())
  ));

REVOKE INSERT, UPDATE ON forum_comments FROM PUBLIC, anon, authenticated;
GRANT INSERT (post_id, parent_comment_id, author_id, content) ON forum_comments TO authenticated;
GRANT UPDATE (content, edited_at, is_deleted) ON forum_comments TO authenticated;

-- ── Votes and reactions ─────────────────────────────────────────────────────
DROP POLICY IF EXISTS "forum_post_votes_insert" ON forum_post_votes;
CREATE POLICY "forum_post_votes_insert" ON forum_post_votes
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id AND EXISTS (
    SELECT 1 FROM forum_posts p
    WHERE p.id = forum_post_votes.post_id AND private.is_server_member(p.space_id, auth.uid())
  ));

DROP POLICY IF EXISTS "forum_post_votes_update" ON forum_post_votes;
CREATE POLICY "forum_post_votes_update" ON forum_post_votes
  FOR UPDATE TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id AND EXISTS (
    SELECT 1 FROM forum_posts p
    WHERE p.id = forum_post_votes.post_id AND private.is_server_member(p.space_id, auth.uid())
  ));

DROP POLICY IF EXISTS "fcv_insert" ON forum_comment_votes;
CREATE POLICY "fcv_insert" ON forum_comment_votes
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id AND EXISTS (
    SELECT 1 FROM forum_comments c JOIN forum_posts p ON p.id = c.post_id
    WHERE c.id = forum_comment_votes.comment_id AND private.is_server_member(p.space_id, auth.uid())
  ));

DROP POLICY IF EXISTS "fcv_update" ON forum_comment_votes;
CREATE POLICY "fcv_update" ON forum_comment_votes
  FOR UPDATE TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id AND EXISTS (
    SELECT 1 FROM forum_comments c JOIN forum_posts p ON p.id = c.post_id
    WHERE c.id = forum_comment_votes.comment_id AND private.is_server_member(p.space_id, auth.uid())
  ));

DROP POLICY IF EXISTS "fcr_insert" ON forum_comment_reactions;
CREATE POLICY "fcr_insert" ON forum_comment_reactions
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id AND EXISTS (
    SELECT 1 FROM forum_comments c JOIN forum_posts p ON p.id = c.post_id
    WHERE c.id = forum_comment_reactions.comment_id AND private.is_server_member(p.space_id, auth.uid())
  ));
