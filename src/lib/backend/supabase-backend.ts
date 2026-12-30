import type { Profile, Server, SpaceInvitation, Channel, ChannelCategory, Member, Message, Attachment, Reaction, Ban, DirectMessageGroup, DirectMessage, Role, UserRole, ChannelRoleOverride, CommunitySettings, AuditLog, Report, Mute, AutomodRule, Poll, PollOption, PollVote, AppEvent, EventRsvp, CommunityInvite, NotificationPreference, DmNotificationPreference, ForumPost, ForumCollaborator, ForumComment, ForumCommentVote, ForumCommentReaction, ForumVote, PageContent, Integration, IntegrationFieldSchema, UserIntegration, UserFieldVisibility, SpaceIntegrationRequirement, Board, BoardSummary, BoardWithItems } from '@/lib/types'
import { isUuid } from '@/lib/boards'
import type { Backend } from './types'
import { supabase } from '@/lib/supabase'
import type { SupabaseClient } from '@supabase/supabase-js'
import { serializePermissions, PermissionPresets, Permission } from '@/lib/permissions'
import {
  assertIntegrationUrl,
  parseIntegrationPayload,
  isFieldVisibleTo,
  INTEGRATION_FETCH_TIMEOUT_MS,
} from '@/lib/integrations'
import { signInMethodsFromSettings } from '@/lib/signInMethods'
import { isSessionSignedOut, sessionIdOfStoredSession } from '@/lib/singleSignOut'

/**
 * Sign out, and always clear the locally stored session.
 *
 * When the sign-out request fails (offline, 5xx), supabase-js returns the
 * error and leaves the stored session in place (checked against auth-js
 * 2.97.0), so the user would still be signed in after the reload that follows.
 * In that case remove the session locally the same way a successful sign-out
 * does: `_removeSession` deletes the session keys from the configured storage
 * (localStorage plus the shared cookie, via lib/supabase.ts) and emits
 * SIGNED_OUT. It is internal API; src/test/lib/supabase-logout.test.ts runs
 * against the real client and fails if a supabase-js upgrade changes it.
 *
 * The error is still rethrown: the server-side session was not revoked.
 */
async function signOutAndClearLocal(
  client: SupabaseClient,
  options?: Parameters<SupabaseClient['auth']['signOut']>[0],
): Promise<void> {
  let failure: unknown
  try {
    const { error } = await client.auth.signOut(options)
    failure = error
  } catch (err) {
    failure = err ?? new Error('Sign-out failed')
  }
  if (!failure) return

  const auth = client.auth as unknown as { _removeSession?: () => Promise<void> }
  try {
    await auth._removeSession?.()
  } catch {
    // Keep the original sign-out error.
  }
  throw failure
}

/**
 * Whether the session in the client's storage is listed in the single
 * sign-out marker. Reads the stored value directly, without the refresh
 * that getSession() may start. `storage` and `storageKey` are internal
 * auth-js fields (like `_removeSession` above);
 * src/test/lib/supabase-session-cookie.test.ts runs this against the real
 * client.
 */
function storedSessionSignedOut(client: SupabaseClient): boolean {
  const auth = client.auth as unknown as {
    storage?: { getItem(key: string): unknown }
    storageKey?: string
  }
  try {
    if (!auth.storage || !auth.storageKey) return false
    const stored = auth.storage.getItem(auth.storageKey)
    return typeof stored === 'string' && isSessionSignedOut(sessionIdOfStoredSession(stored))
  } catch {
    return false
  }
}

const BOARD_OWNER = 'owner:profiles!owner_id(id, username, display_name, avatar_url)'
const BOARD_SUMMARY = `*, ${BOARD_OWNER}, items:board_items(count)`
type RawBoardSummary = Omit<BoardSummary, 'item_count'> & { items: { count: number }[] }
function toBoardSummary({ items, ...board }: RawBoardSummary): BoardSummary {
  return { ...board, item_count: items[0]?.count ?? 0 }
}

export function createSupabaseBackend(injectedClient?: SupabaseClient): Backend {
  const client = injectedClient ?? (supabase as SupabaseClient)

  return {
    auth: {
      async login(email: string, password: string) {
        const { error } = await client.auth.signInWithPassword({ email, password })
        if (error) throw error
      },

      async signInMethods() {
        try {
          const res = await fetch(`${import.meta.env.VITE_SUPABASE_URL}/auth/v1/settings`, {
            headers: { apikey: import.meta.env.VITE_SUPABASE_ANON_KEY },
          })
          if (!res.ok) throw new Error(`settings: ${res.status}`)
          return signInMethodsFromSettings(await res.json(), import.meta.env.VITE_EMAIL_SIGN_UP === 'true')
        } catch {
          return { github: true, google: false, emailSignUp: false }
        }
      },

      async register(email: string, password: string, username: string) {
        const { data, error } = await client.auth.signUp({
          email,
          password,
          options: { data: { username } },
        })
        if (error) throw error
        // session is null when email confirmation is required
        return { needsConfirmation: data.session === null }
      },

      async loginWithOAuth(provider: string) {
        const { error } = await client.auth.signInWithOAuth({
          provider: provider as 'github' | 'google',
          options: { redirectTo: `${window.location.origin}/channels/@me` },
        })
        if (error) throw error
      },

      async logout() {
        // This device only. supabase-js defaults to scope 'global', which would
        // also end the user's sessions on every other device.
        await signOutAndClearLocal(client, { scope: 'local' })
      },

      async logoutGlobal() {
        await signOutAndClearLocal(client, { scope: 'global' })
      },

      isSignedOutElsewhere() {
        return storedSessionSignedOut(client)
      },

      async resetPassword(email: string) {
        const { error } = await client.auth.resetPasswordForEmail(email, {
          redirectTo: `${window.location.origin}/reset-password`,
        })
        if (error) throw error
      },

      async updatePassword(newPassword: string) {
        const { error } = await client.auth.updateUser({ password: newPassword })
        if (error) throw error
      },

      init(onSession) {
        // Use only onAuthStateChange — it fires with INITIAL_SESSION on first call,
        // covering both normal sessions and OAuth PKCE code exchange.
        // Using getSession() alongside it creates a race: getSession() can resolve
        // with null before the PKCE exchange completes, setting loading=false with
        // isAuthenticated=false, causing the router guard to redirect to login.
        client.auth.onAuthStateChange((_event, session) => {
          if (session) {
            onSession({
              user: { id: session.user.id, email: session.user.email ?? '' },
              access_token: session.access_token,
            })
          } else {
            onSession(null)
          }
        })
      },
    },

    profiles: {
      async get(id: string) {
        const { data, error } = await client.from('profiles').select('*').eq('id', id).single()
        if (error) throw error
        return data as Profile
      },

      async update(id: string, updates: Partial<Profile>) {
        const { data, error } = await client
          .from('profiles')
          .update({ ...updates, updated_at: new Date().toISOString() })
          .eq('id', id)
          .select()
          .single()
        if (error) throw error
        return data as Profile
      },

      async uploadAvatar(userId: string, file: File) {
        const fileExt = file.name.split('.').pop()
        const filePath = `${userId}/avatar.${fileExt}`
        const { error: uploadError } = await client.storage
          .from('avatars')
          .upload(filePath, file, { upsert: true })
        if (uploadError) throw uploadError
        const { data } = client.storage.from('avatars').getPublicUrl(filePath)
        return data.publicUrl
      },

      async getByUsername(username: string) {
        const { data, error } = await client.from('profiles').select('*').eq('username', username).single()
        if (error) throw error
        return data as Profile
      },

      async updatePage(userId: string, page: PageContent | null) {
        const { data, error } = await client
          .from('profiles')
          .update({ profile_page: page, updated_at: new Date().toISOString() })
          .eq('id', userId)
          .select()
          .single()
        if (error) throw error
        return data as Profile
      },

      async completeOnboarding(userId: string) {
        const { error } = await client
          .from('profiles')
          .update({ onboarding_complete: true, updated_at: new Date().toISOString() })
          .eq('id', userId)
        if (error) throw error
      },

      async listPending() {
        const { data, error } = await client
          .from('profiles')
          .select('*')
          .eq('account_status', 'pending')
          .order('created_at', { ascending: true })
        if (error) throw error
        return data as Profile[]
      },

      async approve(userId: string) {
        const { error } = await client
          .from('profiles')
          .update({ account_status: 'active' })
          .eq('id', userId)
        if (error) throw error
      },

      async reject(userId: string) {
        const { error } = await client
          .from('profiles')
          .update({ account_status: 'rejected' })
          .eq('id', userId)
        if (error) throw error
      },

      async search(query: string, excludeUserId: string) {
        const { data, error } = await client
          .from('profiles')
          .select('*')
          .neq('id', excludeUserId)
          .or(`username.ilike.%${query}%,display_name.ilike.%${query}%`)
          .limit(20)
        if (error) throw error
        return data as Profile[]
      },
    },

    servers: {
      async list(userId: string) {
        const { data, error } = await client
          .from('members')
          .select('server_id, servers(*)')
          .eq('user_id', userId)
        if (error) throw error
        return (data ?? []).map((row: Record<string, unknown>) => row.servers as Server)
      },

      async get(id: string) {
        const { data, error } = await client.from('servers').select('*').eq('id', id).single()
        if (error) throw error
        return data as Server
      },

      async create(input, ownerId) {
        const { data, error } = await client
          .from('servers')
          .insert({ ...input, owner_id: ownerId })
          .select()
          .single()
        if (error) throw error
        const server = data as Server

        // Auto-join owner as 'owner' role (required for RLS to allow subsequent reads)
        await client.from('members').insert({ server_id: server.id, user_id: ownerId, role: 'owner' })

        // Auto-create default #general channel
        await client.from('channels').insert({
          server_id: server.id,
          name: 'general',
          description: 'General discussion',
          type: 'text',
          position: 0,
          is_default: true,
          slowmode_seconds: 0,
        })

        // Seed system roles
        const { data: seededRoles } = await client.from('roles').insert([
          { server_id: server.id, name: 'Owner', color: '#f97316', position: 0, permissions: serializePermissions(Permission.ADMINISTRATOR), is_default: false, is_system: true },
          { server_id: server.id, name: 'Admin', color: '#3b82f6', position: 10, permissions: serializePermissions(PermissionPresets.ADMIN), is_default: false, is_system: true },
          { server_id: server.id, name: 'Moderator', color: '#a855f7', position: 20, permissions: serializePermissions(PermissionPresets.MODERATOR), is_default: false, is_system: true },
          { server_id: server.id, name: 'Member', color: null, position: 30, permissions: serializePermissions(PermissionPresets.MEMBER), is_default: true, is_system: true },
        ]).select()

        // Assign Owner role to creator
        if (seededRoles) {
          const ownerRole = (seededRoles as Role[]).find((r) => r.name === 'Owner')
          if (ownerRole) {
            await client.from('user_roles').insert({ user_id: ownerId, role_id: ownerRole.id })
          }
        }

        return server
      },

      async update(id, updates) {
        const { data, error } = await client
          .from('servers')
          .update(updates)
          .eq('id', id)
          .select()
          .single()
        if (error) throw error
        return data as Server
      },

      async delete(id) {
        const { error } = await client.from('servers').delete().eq('id', id)
        if (error) throw error
      },

      async getByInviteCode(code) {
        const { data, error } = await client.rpc('get_space_by_invite', { p_code: code }).single()
        if (error) throw error
        return data as SpaceInvitation
      },

      async getInviteCode(id) {
        const { data, error } = await client.from('space_invite_codes').select('code').eq('server_id', id).single()
        if (error) throw error
        return data.code as string
      },

      async joinWithCode(code) {
        const { data, error } = await client.rpc('join_space', { p_code: code })
        if (error) throw error
        return data as string
      },

      async regenerateInviteCode(id) {
        const { data, error } = await client.rpc('regenerate_space_invite', { p_server_id: id })
        if (error) throw error
        return data as string
      },
    },

    channels: {
      async list(serverId: string) {
        const { data, error } = await client
          .from('channels')
          .select('*')
          .eq('server_id', serverId)
          .order('position')
        if (error) throw error
        return data as Channel[]
      },

      async get(id: string) {
        const { data, error } = await client.from('channels').select('*').eq('id', id).single()
        if (error) throw error
        return data as Channel
      },

      async create(input) {
        const { data, error } = await client.from('channels').insert(input).select().single()
        if (error) throw error
        return data as Channel
      },

      async update(id, updates) {
        const { data, error } = await client
          .from('channels')
          .update(updates)
          .eq('id', id)
          .select()
          .single()
        if (error) throw error
        return data as Channel
      },

      async delete(id) {
        const { count, error } = await client.from('channels').delete({ count: 'exact' }).eq('id', id)
        if (error) throw error
        if (!count) throw new Error("You can't delete this channel")
      },
    },

    members: {
      async list(serverId: string) {
        const { data, error } = await client
          .from('members')
          .select('*, profile:profiles!user_id(*)')
          .eq('server_id', serverId)
        if (error) throw error
        return data as (Member & { profile: Profile })[]
      },

      async getMyRoles(userId: string) {
        const { data, error } = await client
          .from('members')
          .select('server_id, role')
          .eq('user_id', userId)
        if (error) throw error
        return (data ?? []) as { server_id: string; role: string }[]
      },

      async join(serverId: string, userId: string) {
        // Insert without .select() to avoid RETURNING * triggering the SELECT
        // RLS policy before is_server_member() sees the new row.
        const { error } = await client
          .from('members')
          .insert({ server_id: serverId, user_id: userId, role: 'member' })
        if (error) throw error

        // The database gives the roles for new members (migration 074).
        // Fetch the member row in a separate query (now the user is a member)
        const { data, error: fetchError } = await client
          .from('members')
          .select()
          .eq('server_id', serverId)
          .eq('user_id', userId)
          .single()
        if (fetchError) throw fetchError
        return data as Member
      },

      async leave(serverId: string, userId: string) {
        const { error } = await client
          .from('members')
          .delete()
          .eq('server_id', serverId)
          .eq('user_id', userId)
        if (error) throw error
      },

      async kick(serverId: string, userId: string) {
        // A refused delete is no error, it just finds no row.
        const { count, error } = await client
          .from('members')
          .delete({ count: 'exact' })
          .eq('server_id', serverId)
          .eq('user_id', userId)
        if (error) throw error
        if (!count) throw new Error("You can't remove this person")
      },

      async updateRole(serverId: string, userId: string, role) {
        const { data, error } = await client
          .from('members')
          .update({ role })
          .eq('server_id', serverId)
          .eq('user_id', userId)
          .select()
          .single()
        if (error) throw error
        return data as Member
      },
    },

    messages: {
      async list(channelId: string, before?: string, limit = 50) {
        const now = new Date().toISOString()
        let query = client
          .from('messages')
          .select('*, profile:profiles!author_id(*)')
          .eq('channel_id', channelId)
          .or(`expires_at.is.null,expires_at.gt.${now}`)
          .order('created_at', { ascending: false })
          .limit(limit + 1)
        if (before) query = query.lt('created_at', before)
        const { data, error } = await query
        if (error) throw error
        const hasMore = data.length > limit
        const messages = (hasMore ? data.slice(0, limit) : data).reverse()
        return { messages: messages as (Message & { profile: Profile })[], hasMore }
      },

      async send(channelId: string, authorId: string, content: string, replyToId?: string | null, attachments: Attachment[] = []) {
        const { data, error } = await client
          .from('messages')
          .insert({ channel_id: channelId, author_id: authorId, content, reply_to_id: replyToId ?? null, attachments })
          .select('*, profile:profiles!author_id(*)')
          .single()
        if (error) throw error
        return data as Message & { profile: Profile }
      },

      async edit(id: string, content: string) {
        const { data, error } = await client
          .from('messages')
          .update({ content, edited_at: new Date().toISOString() })
          .eq('id', id)
          .select()
          .single()
        if (error) throw error
        return data as Message
      },

      async delete(id: string) {
        const { count, error } = await client.from('messages').delete({ count: 'exact' }).eq('id', id)
        if (error) throw error
        if (!count) throw new Error("You can't delete this message")
      },

      async pin(id: string) {
        const { data, error } = await client
          .from('messages')
          .update({ is_pinned: true })
          .eq('id', id)
          .select()
          .single()
        if (error) throw error
        return data as Message
      },

      async unpin(id: string) {
        const { data, error } = await client
          .from('messages')
          .update({ is_pinned: false })
          .eq('id', id)
          .select()
          .single()
        if (error) throw error
        return data as Message
      },

      async listPinned(channelId: string) {
        const now = new Date().toISOString()
        const { data, error } = await client
          .from('messages')
          .select('*, profile:profiles!author_id(*)')
          .eq('channel_id', channelId)
          .eq('is_pinned', true)
          .or(`expires_at.is.null,expires_at.gt.${now}`)
          .order('created_at')
        if (error) throw error
        return data as (Message & { profile: Profile })[]
      },

      async upload(file: File, userId: string) {
        const path = `${userId}/${Date.now()}-${file.name}`
        const { error } = await client.storage.from('attachments').upload(path, file)
        if (error) throw error
        const { data } = client.storage.from('attachments').getPublicUrl(path)
        return { path, publicUrl: data.publicUrl }
      },

      async search(channelId: string, query: string, limit = 25) {
        const now = new Date().toISOString()
        const { data, error } = await client
          .from('messages')
          .select('*, profile:profiles!author_id(*)')
          .eq('channel_id', channelId)
          .textSearch('search_tsv', query, { type: 'websearch' })
          .or(`expires_at.is.null,expires_at.gt.${now}`)
          .order('created_at', { ascending: false })
          .limit(limit)
        if (error) throw error
        return data as (Message & { profile: Profile })[]
      },

    },

    categories: {
      async list(serverId: string) {
        const { data, error } = await client
          .from('channel_categories')
          .select('*')
          .eq('server_id', serverId)
          .order('position')
        if (error) throw error
        return data as ChannelCategory[]
      },

      async create(input) {
        const { data, error } = await client
          .from('channel_categories')
          .insert({ ...input, name: input.name.toUpperCase() })
          .select()
          .single()
        if (error) throw error
        return data as ChannelCategory
      },

      async update(id, updates) {
        const { data, error } = await client
          .from('channel_categories')
          .update(updates)
          .eq('id', id)
          .select()
          .single()
        if (error) throw error
        return data as ChannelCategory
      },

      // The database takes the channels out of the category.
      async delete(id) {
        const { count, error } = await client.from('channel_categories').delete({ count: 'exact' }).eq('id', id)
        if (error) throw error
        if (!count) throw new Error("You can't delete this category")
      },
    },

    reactions: {
      async listByChannel(channelId: string) {
        const { data, error } = await client
          .from('reactions')
          .select('*, messages!inner(channel_id)')
          .eq('messages.channel_id', channelId)
        if (error) throw error
        return data as Reaction[]
      },

      async add(messageId: string, userId: string, emoji: string) {
        const { data, error } = await client
          .from('reactions')
          .insert({ message_id: messageId, user_id: userId, emoji })
          .select()
          .single()
        if (error) throw error
        return data as Reaction
      },

      async remove(messageId: string, userId: string, emoji: string) {
        const { error } = await client
          .from('reactions')
          .delete()
          .eq('message_id', messageId)
          .eq('user_id', userId)
          .eq('emoji', emoji)
        if (error) throw error
      },
    },

    bans: {
      async list(serverId: string) {
        const { data, error } = await client
          .from('bans')
          .select('*, profile:profiles!user_id(*)')
          .eq('server_id', serverId)
        if (error) throw error
        return data as (Ban & { profile: Profile })[]
      },

      // The database ends the membership (migration 070).
      async add(serverId: string, userId: string, bannedBy: string, reason = '') {
        const { data, error } = await client
          .from('bans')
          .insert({ server_id: serverId, user_id: userId, banned_by: bannedBy, reason })
          .select()
          .single()
        if (error) throw error
        return data as Ban
      },

      async remove(serverId: string, userId: string) {
        const { count, error } = await client
          .from('bans')
          .delete({ count: 'exact' })
          .eq('server_id', serverId)
          .eq('user_id', userId)
        if (error) throw error
        if (!count) throw new Error("You can't lift this ban")
      },

      async check(serverId: string, userId: string) {
        const { data } = await client
          .from('bans')
          .select('user_id')
          .eq('server_id', serverId)
          .eq('user_id', userId)
          .maybeSingle()
        return !!data
      },
    },

    dm: {
      async listGroups(userId: string) {
        const { data, error } = await client
          .from('direct_message_members')
          .select('dm_group_id, direct_message_groups(*)')
          .eq('user_id', userId)
        if (error) throw error
        // For each group, fetch other member's profile and last message
        const result = []
        for (const row of (data ?? [])) {
          const group = (row as Record<string, unknown>).direct_message_groups as DirectMessageGroup
          const { data: members } = await client
            .from('direct_message_members')
            .select('user_id, profiles(*)')
            .eq('dm_group_id', group.id)
            .neq('user_id', userId)
            .maybeSingle()
          const { data: lastMsg } = await client
            .from('direct_messages')
            .select('*')
            .eq('dm_group_id', group.id)
            .or(`expires_at.is.null,expires_at.gt.${new Date().toISOString()}`)
            .order('created_at', { ascending: false })
            .limit(1)
            .maybeSingle()
          if (members) {
            result.push({
              ...group,
              otherUser: (members as Record<string, unknown>).profiles as Profile,
              lastMessage: lastMsg as DirectMessage | null,
            })
          }
        }
        return result
      },

      async getOrCreate(userId: string, otherUserId: string) {
        // Find existing group
        const { data: myGroups } = await client
          .from('direct_message_members')
          .select('dm_group_id')
          .eq('user_id', userId)
        const myGroupIds = (myGroups ?? []).map((r: Record<string, unknown>) => r.dm_group_id as string)

        if (myGroupIds.length > 0) {
          const { data: shared } = await client
            .from('direct_message_members')
            .select('dm_group_id, direct_message_groups!inner(is_group)')
            .eq('user_id', otherUserId)
            .in('dm_group_id', myGroupIds)
          const existing = (shared ?? []).find(
            (r: Record<string, unknown>) =>
              !(r.direct_message_groups as DirectMessageGroup).is_group,
          )
          if (existing) {
            const { data: group } = await client
              .from('direct_message_groups')
              .select('*')
              .eq('id', (existing as Record<string, unknown>).dm_group_id)
              .single()
            return group as DirectMessageGroup
          }
        }

        // Create new group — pre-generate the UUID so we can insert members
        // BEFORE selecting the group back. The dm_groups_select policy requires
        // the user to be in direct_message_members, so we must add members first
        // or the INSERT...RETURNING will be blocked by RLS (42501).
        const groupId = crypto.randomUUID()
        const { error: createError } = await client
          .from('direct_message_groups')
          .insert({ id: groupId, is_group: false })
        if (createError) throw createError
        // The on_dm_group_created trigger already inserts the creator (userId),
        // so use upsert/ignoreDuplicates to avoid a 409 on that row.
        const { error: membersError } = await client.from('direct_message_members').upsert(
          [
            { dm_group_id: groupId, user_id: userId },
            { dm_group_id: groupId, user_id: otherUserId },
          ],
          { onConflict: 'dm_group_id,user_id', ignoreDuplicates: true },
        )
        if (membersError) throw membersError
        const { data: group, error: fetchError } = await client
          .from('direct_message_groups')
          .select('*')
          .eq('id', groupId)
          .single()
        if (fetchError) throw fetchError
        return group as DirectMessageGroup
      },

      async listMessages(dmGroupId: string) {
        const now = new Date().toISOString()
        const { data, error } = await client
          .from('direct_messages')
          .select('*, profile:profiles!author_id(*)')
          .eq('dm_group_id', dmGroupId)
          .or(`expires_at.is.null,expires_at.gt.${now}`)
          .order('created_at')
        if (error) throw error
        return data as (DirectMessage & { profile: Profile })[]
      },

      async sendMessage(dmGroupId: string, authorId: string, content: string, replyToId?: string | null) {
        const { data, error } = await client
          .from('direct_messages')
          .insert({ dm_group_id: dmGroupId, author_id: authorId, content, reply_to_id: replyToId ?? null })
          .select('*, profile:profiles!author_id(*)')
          .single()
        if (error) throw error
        return data as DirectMessage & { profile: Profile }
      },

      async editMessage(id: string, content: string) {
        const { data, error } = await client
          .from('direct_messages')
          .update({ content, edited_at: new Date().toISOString() })
          .eq('id', id)
          .select()
          .single()
        if (error) throw error
        return data as DirectMessage
      },

      async deleteMessage(id: string) {
        const { error } = await client.from('direct_messages').delete().eq('id', id)
        if (error) throw error
      },
    },

    roles: {
      async list(serverId: string) {
        const { data, error } = await client
          .from('roles')
          .select('*')
          .eq('server_id', serverId)
          .order('position')
        if (error) throw error
        return (data ?? []).map((r: Record<string, unknown>) => ({ ...r, permissions: String(r.permissions) }) as Role)
      },

      async create(input) {
        const { data, error } = await client.from('roles').insert(input).select().single()
        if (error) throw error
        const r = data as Record<string, unknown>
        return { ...r, permissions: String(r.permissions) } as Role
      },

      async update(id, updates) {
        const { data, error } = await client.from('roles').update(updates).eq('id', id).select().single()
        if (error) throw error
        const r = data as Record<string, unknown>
        return { ...r, permissions: String(r.permissions) } as Role
      },

      async delete(id) {
        const { count, error } = await client.from('roles').delete({ count: 'exact' }).eq('id', id)
        if (error) throw error
        if (!count) throw new Error("You can't delete this role")
      },

      async listUserRoles(serverId: string, userId: string) {
        const { data, error } = await client
          .from('user_roles')
          .select('roles(*)')
          .eq('user_id', userId)
        if (error) throw error
        return (data ?? [])
          .map((row: Record<string, unknown>) => {
            const r = row.roles as Record<string, unknown>
            return { ...r, permissions: String(r.permissions) } as Role
          })
          .filter((r) => r.server_id === serverId)
      },

      async assignRole(userId: string, roleId: string) {
        const { data, error } = await client
          .from('user_roles')
          .insert({ user_id: userId, role_id: roleId })
          .select()
          .single()
        if (error) throw error
        return data as UserRole
      },

      async removeRole(userId: string, roleId: string) {
        const { count, error } = await client
          .from('user_roles')
          .delete({ count: 'exact' })
          .eq('user_id', userId)
          .eq('role_id', roleId)
        if (error) throw error
        if (!count) throw new Error("You can't take this role away")
      },

      async listChannelOverrides(channelId: string) {
        const { data, error } = await client
          .from('channel_role_overrides')
          .select('*')
          .eq('channel_id', channelId)
        if (error) throw error
        return (data ?? []).map((o: Record<string, unknown>) => ({
          ...o,
          allow: String(o.allow),
          deny: String(o.deny),
        }) as ChannelRoleOverride)
      },

      async setChannelOverride(channelId: string, roleId: string, allow: string, deny: string) {
        const { data, error } = await client
          .from('channel_role_overrides')
          .upsert({ channel_id: channelId, role_id: roleId, allow, deny })
          .select()
          .single()
        if (error) throw error
        const o = data as Record<string, unknown>
        return { ...o, allow: String(o.allow), deny: String(o.deny) } as ChannelRoleOverride
      },

      async deleteChannelOverride(channelId: string, roleId: string) {
        const { error } = await client
          .from('channel_role_overrides')
          .delete()
          .eq('channel_id', channelId)
          .eq('role_id', roleId)
        if (error) throw error
      },
    },

    community: {
      async get() {
        const { data, error } = await client
          .from('community_settings')
          .select('*')
          .limit(1)
          .maybeSingle()
        if (error) throw error
        if (!data) throw new Error('Community settings not initialized — run db reset')
        return data as CommunitySettings
      },

      async update(updates) {
        const { data: existing } = await client.from('community_settings').select('id').limit(1).maybeSingle()
        if (!existing) throw new Error('Community settings not found')
        const { data, error } = await client
          .from('community_settings')
          .update({ ...updates, updated_at: new Date().toISOString() })
          .eq('id', (existing as { id: string }).id)
          .select()
          .single()
        if (error) throw error
        return data as CommunitySettings
      },
    },

    audit_log: {
      async log(serverId, actorId, action, targetType, targetId, details = {}) {
        const { error } = await client.from('audit_log').insert({ server_id: serverId, actor_id: actorId, action, target_type: targetType, target_id: targetId, details })
        if (error) throw error
      },

      async list(serverId, offset = 0, limit = 50) {
        let query = client.from('audit_log').select('*')
        if (serverId) query = query.eq('server_id', serverId)
        const { data, error } = await query.order('created_at', { ascending: false }).range(offset, offset + limit - 1)
        if (error) throw error
        return data as AuditLog[]
      },
    },

    reports: {
      async list(serverId, status, offset = 0, limit = 50) {
        let query = client.from('reports').select('*, reporter_profile:reporter_id(id,username,display_name,avatar_url), reviewer_profile:reviewed_by(id,username,display_name,avatar_url)')
        if (serverId) query = query.eq('server_id', serverId)
        if (status) query = query.eq('status', status)
        const { data, error } = await query.order('created_at', { ascending: false }).range(offset, offset + limit - 1)
        if (error) throw error
        type RawReport = Report & { reporter_profile: Profile; reviewer_profile: Profile | null }
        return (data as RawReport[]).map((r) => ({ ...r, reporter_profile: r.reporter_profile, reviewer_profile: r.reviewer_profile }))
      },

      async create(data) {
        const { data: report, error } = await client.from('reports').insert(data).select().single()
        if (error) throw error
        return report as Report
      },

      async update(id, updates) {
        const resolved_at = updates.status === 'resolved' || updates.status === 'dismissed' ? new Date().toISOString() : undefined
        const { data, error } = await client.from('reports').update({ ...updates, ...(resolved_at ? { resolved_at } : {}) }).eq('id', id).select().single()
        if (error) throw error
        return data as Report
      },
    },

    mutes: {
      async list(serverId) {
        const now = new Date().toISOString()
        const { data, error } = await client
          .from('mutes')
          .select('*, user_profile:user_id(id,username,display_name,avatar_url), muted_by_profile:muted_by(id,username,display_name,avatar_url)')
          .eq('server_id', serverId)
          .or(`expires_at.is.null,expires_at.gt.${now}`)
        if (error) throw error
        type RawMute = Mute & { user_profile: Profile; muted_by_profile: Profile }
        return (data as RawMute[]).map((m) => ({ ...m, user_profile: m.user_profile, muted_by_profile: m.muted_by_profile }))
      },

      async add(serverId, userId, mutedBy, reason = '', expiresAt = null) {
        const { data, error } = await client.from('mutes').upsert({ server_id: serverId, user_id: userId, muted_by: mutedBy, reason, expires_at: expiresAt }).select().single()
        if (error) throw error
        return data as Mute
      },

      async remove(serverId, userId) {
        const { count, error } = await client.from('mutes').delete({ count: 'exact' }).eq('server_id', serverId).eq('user_id', userId)
        if (error) throw error
        if (!count) throw new Error("You can't unmute this person")
      },

      async check(serverId, userId) {
        const now = new Date().toISOString()
        const { data, error } = await client
          .from('mutes')
          .select('*')
          .eq('server_id', serverId)
          .eq('user_id', userId)
          .or(`expires_at.is.null,expires_at.gt.${now}`)
          .single()
        if (error && error.code !== 'PGRST116') throw error
        return data ? (data as Mute) : null
      },
    },

    automod_rules: {
      async list(serverId) {
        const { data, error } = await client.from('automod_rules').select('*').eq('server_id', serverId).order('name')
        if (error) throw error
        return data as AutomodRule[]
      },

      async create(data) {
        const { data: rule, error } = await client.from('automod_rules').insert(data).select().single()
        if (error) throw error
        return rule as AutomodRule
      },

      async update(id, updates) {
        const { data, error } = await client.from('automod_rules').update(updates).eq('id', id).select().single()
        if (error) throw error
        return data as AutomodRule
      },

      async delete(id) {
        const { error } = await client.from('automod_rules').delete().eq('id', id)
        if (error) throw error
      },
    },

    forum: {
      async createPost(spaceId, type, title, createdBy, sourceMessageId = null, body = null) {
        const { data, error } = await client
          .from('forum_posts')
          .insert({ space_id: spaceId, type, title, body, created_by: createdBy, source_message_id: sourceMessageId })
          .select()
          .single()
        if (error) throw error
        // Clear expiry on source message (PTSPH-182)
        if (sourceMessageId) {
          await client.from('messages').update({ expires_at: null, forum_post_id: data.id }).eq('id', sourceMessageId)
        }
        return data as ForumPost
      },

      async getPost(postId) {
        const { data, error } = await client
          .from('forum_posts')
          .select('*, created_by_profile:profiles!created_by(*), source_message:messages!source_message_id(*, profile:profiles!author_id(*)), collaborators:forum_collaborators(*, user:profiles!user_id(*))')
          .eq('id', postId)
          .single()
        if (error) throw error
        return data as ForumPost & { created_by_profile: Profile; source_message: (Message & { profile: Profile }) | null; collaborators: (ForumCollaborator & { user: Profile })[] }
      },

      async listBySpace(spaceId) {
        const { data, error } = await client
          .from('forum_posts')
          .select('*, created_by_profile:profiles!created_by(*)')
          .eq('space_id', spaceId)
          .eq('is_deleted', false)
          .order('created_at', { ascending: false })
        if (error) throw error
        return data as (ForumPost & { created_by_profile: Profile })[]
      },

      async deletePost(postId) {
        const { error } = await client
          .from('forum_posts')
          .update({ is_deleted: true })
          .eq('id', postId)
        if (error) throw error
      },

      async updatePageContent(postId, content, updatedBy, title) {
        const { data, error } = await client
          .from('forum_posts')
          .update({ content, updated_by: updatedBy, ...(title !== undefined ? { title } : {}) })
          .eq('id', postId)
          .select()
          .single()
        if (error) throw error
        return data as ForumPost
      },

      async addCollaborator(postId, userId, invitedBy) {
        const { data, error } = await client
          .from('forum_collaborators')
          .insert({ post_id: postId, user_id: userId, invited_by: invitedBy })
          .select('*, user:profiles!user_id(*)')
          .single()
        if (error) throw error
        return data as ForumCollaborator & { user: Profile }
      },

      async listCollaborators(postId) {
        const { data, error } = await client
          .from('forum_collaborators')
          .select('*, user:profiles!user_id(*)')
          .eq('post_id', postId)
          .order('added_at')
        if (error) throw error
        return data as (ForumCollaborator & { user: Profile })[]
      },

      async removeCollaborator(postId, userId) {
        const { error } = await client
          .from('forum_collaborators')
          .delete()
          .eq('post_id', postId)
          .eq('user_id', userId)
        if (error) throw error
      },

      async addComment(postId, authorId, content, parentCommentId = null) {
        const { data, error } = await client
          .from('forum_comments')
          .insert({ post_id: postId, author_id: authorId, content, parent_comment_id: parentCommentId })
          .select('*, profile:profiles!author_id(*)')
          .single()
        if (error) throw error
        // vote_score starts at 1 due to auto self-vote trigger; RETURNING fires before trigger so override here
        return { ...data, vote_score: 1 } as ForumComment & { profile: Profile }
      },

      async deleteComment(commentId, authorId) {
        const { error } = await client
          .from('forum_comments')
          .update({ is_deleted: true })
          .eq('id', commentId)
          .eq('author_id', authorId)
        if (error) throw error
      },

      async editComment(commentId, authorId, content) {
        const { data, error } = await client
          .from('forum_comments')
          .update({ content, edited_at: new Date().toISOString() })
          .eq('id', commentId)
          .eq('author_id', authorId)
          .select(`*, profile:profiles!author_id(*)`)
          .single()
        if (error) throw error
        return data as ForumComment & { profile: Profile }
      },

      async listComments(postId) {
        const { data, error } = await client
          .from('forum_comments')
          .select('*, profile:profiles!author_id(*)')
          .eq('post_id', postId)
          .order('created_at')
        if (error) throw error
        return data as (ForumComment & { profile: Profile })[]
      },

      async vote(postId, userId, value) {
        const { data, error } = await client
          .from('forum_post_votes')
          .upsert({ post_id: postId, user_id: userId, value }, { onConflict: 'post_id,user_id' })
          .select()
          .single()
        if (error) throw error
        return data as ForumVote
      },

      async removeVote(postId, userId) {
        const { error } = await client
          .from('forum_post_votes')
          .delete()
          .eq('post_id', postId)
          .eq('user_id', userId)
        if (error) throw error
      },

      async getUserVote(postId, userId) {
        const { data } = await client
          .from('forum_post_votes')
          .select('*')
          .eq('post_id', postId)
          .eq('user_id', userId)
          .maybeSingle()
        return data as ForumVote | null
      },

      async voteComment(commentId, userId, value) {
        const { data, error } = await client
          .from('forum_comment_votes')
          .upsert({ comment_id: commentId, user_id: userId, value })
          .select()
          .single()
        if (error) throw error
        return data as ForumCommentVote
      },

      async removeCommentVote(commentId, userId) {
        const { error } = await client
          .from('forum_comment_votes')
          .delete()
          .eq('comment_id', commentId)
          .eq('user_id', userId)
        if (error) throw error
      },

      async getUserCommentVotes(postId, userId) {
        const { data: comments } = await client.from('forum_comments').select('id').eq('post_id', postId)
        const ids = (comments ?? []).map((c: { id: string }) => c.id)
        if (!ids.length) return []
        const { data, error } = await client.from('forum_comment_votes').select('*').eq('user_id', userId).in('comment_id', ids)
        if (error) throw error
        return (data ?? []) as ForumCommentVote[]
      },

      async reactToComment(commentId, userId, emoji) {
        const { data, error } = await client
          .from('forum_comment_reactions')
          .upsert({ comment_id: commentId, user_id: userId, emoji })
          .select()
          .single()
        if (error) throw error
        return data as ForumCommentReaction
      },

      async removeCommentReaction(commentId, userId, emoji) {
        const { error } = await client
          .from('forum_comment_reactions')
          .delete()
          .eq('comment_id', commentId)
          .eq('user_id', userId)
          .eq('emoji', emoji)
        if (error) throw error
      },

      async listCommentReactions(postId) {
        const { data: comments } = await client.from('forum_comments').select('id').eq('post_id', postId)
        const ids = (comments ?? []).map((c: { id: string }) => c.id)
        if (!ids.length) return []
        const { data, error } = await client.from('forum_comment_reactions').select('*').in('comment_id', ids).order('created_at')
        if (error) throw error
        return (data ?? []) as ForumCommentReaction[]
      },
    },

    polls: {
      async create(channelId, question, optionTexts, createdBy) {
        const { data: poll, error: pe } = await client
          .from('polls')
          .insert({ channel_id: channelId, question, created_by: createdBy })
          .select()
          .single()
        if (pe) throw pe
        const optionRows = optionTexts.map((text, i) => ({ poll_id: (poll as Poll).id, text, position: i }))
        const { data: options, error: oe } = await client.from('poll_options').insert(optionRows).select()
        if (oe) throw oe
        return { ...(poll as Poll), options: options as PollOption[] }
      },

      async vote(pollId, optionId, userId) {
        const { data, error } = await client
          .from('poll_votes')
          .upsert({ poll_id: pollId, user_id: userId, option_id: optionId })
          .select()
          .single()
        if (error) throw error
        return data as PollVote
      },

      async getResults(pollId, userId) {
        const [{ data: poll, error: pe }, { data: options, error: oe }, { data: votes, error: ve }] = await Promise.all([
          client.from('polls').select('*').eq('id', pollId).single(),
          client.from('poll_options').select('*').eq('poll_id', pollId).order('position'),
          client.from('poll_votes').select('*').eq('poll_id', pollId),
        ])
        if (pe) throw pe
        if (oe) throw oe
        if (ve) throw ve
        const typedVotes = votes as PollVote[]
        const myVote = typedVotes.find((v) => v.user_id === userId)?.option_id ?? null
        return {
          poll: poll as Poll,
          options: (options as PollOption[]).map((o) => ({ ...o, vote_count: typedVotes.filter((v) => v.option_id === o.id).length })),
          myVote,
          total_votes: typedVotes.length,
        }
      },

      async close(pollId) {
        const { data, error } = await client
          .from('polls')
          .update({ closed_at: new Date().toISOString() })
          .eq('id', pollId)
          .select()
          .single()
        if (error) throw error
        return data as Poll
      },

      async delete(pollId) {
        const { count, error } = await client.from('polls').delete({ count: 'exact' }).eq('id', pollId)
        if (error) throw error
        if (!count) throw new Error("You can't delete this poll")
      },

      async listByChannel(channelId, userId) {
        const { data: polls, error: pe } = await client
          .from('polls').select('*').eq('channel_id', channelId).order('created_at')
        if (pe) throw pe
        const pollIds = (polls as Poll[]).map((p) => p.id)
        if (pollIds.length === 0) return []
        const [{ data: options, error: oe }, { data: votes, error: ve }] = await Promise.all([
          client.from('poll_options').select('*').in('poll_id', pollIds).order('position'),
          client.from('poll_votes').select('*').in('poll_id', pollIds),
        ])
        if (oe) throw oe
        if (ve) throw ve
        return (polls as Poll[]).map((poll) => {
          const pollOptions = (options as PollOption[]).filter((o) => o.poll_id === poll.id)
          const pollVotes = (votes as PollVote[]).filter((v) => v.poll_id === poll.id)
          return {
            poll,
            options: pollOptions.map((o) => ({ ...o, vote_count: pollVotes.filter((v) => v.option_id === o.id).length })),
            myVote: pollVotes.find((v) => v.user_id === userId)?.option_id ?? null,
            total_votes: pollVotes.length,
          }
        })
      },
    },

    events: {
      async list(serverId) {
        const { data, error } = await client.from('events').select('*').eq('server_id', serverId).order('start_at')
        if (error) throw error
        return data as AppEvent[]
      },

      async create(data) {
        const { data: event, error } = await client.from('events').insert(data).select().single()
        if (error) throw error
        return event as AppEvent
      },

      async rsvp(eventId, userId, status) {
        const { data, error } = await client
          .from('event_rsvps')
          .upsert({ event_id: eventId, user_id: userId, status })
          .select()
          .single()
        if (error) throw error
        return data as EventRsvp
      },

      async getRsvps(eventIds) {
        if (eventIds.length === 0) return []
        const { data, error } = await client.from('event_rsvps').select('*').in('event_id', eventIds)
        if (error) throw error
        return data as EventRsvp[]
      },

      async delete(eventId) {
        const { count, error } = await client.from('events').delete({ count: 'exact' }).eq('id', eventId)
        if (error) throw error
        if (!count) throw new Error("You can't delete this event")
      },
    },

    boards: {
      async listPublished() {
        const { data, error } = await client.from('boards').select(BOARD_SUMMARY).eq('status', 'published').order('published_at', { ascending: false })
        if (error) throw error
        return (data as unknown as RawBoardSummary[]).map(toBoardSummary)
      },

      async listOwn(userId) {
        const { data, error } = await client.from('boards').select(BOARD_SUMMARY).eq('owner_id', userId).order('updated_at', { ascending: false })
        if (error) throw error
        return (data as unknown as RawBoardSummary[]).map(toBoardSummary)
      },

      async listHidden() {
        const { data, error } = await client.from('boards').select(BOARD_SUMMARY).eq('status', 'hidden').order('updated_at', { ascending: false })
        if (error) throw error
        return (data as unknown as RawBoardSummary[]).map(toBoardSummary)
      },

      async get(idOrSlug) {
        const { data, error } = await client
          .from('boards')
          .select(`*, ${BOARD_OWNER}, items:board_items(*)`)
          .eq(isUuid(idOrSlug) ? 'id' : 'slug', idOrSlug)
          .maybeSingle()
        if (error) throw error
        const board = data as unknown as BoardWithItems | null
        board?.items.sort((a, b) => a.position - b.position)
        return board
      },

      async create(input) {
        const { data, error } = await client.from('boards').insert(input).select().single()
        if (error) throw error
        return data as Board
      },

      async update(id, updates) {
        const { data, error } = await client.from('boards').update(updates).eq('id', id).select().single()
        if (error) throw error
        return data as Board
      },

      // Two requests, each its own transaction. Adding first keeps a published
      // board complete in between, which the database checks after each.
      async saveItems(id, items) {
        if (items.length > 0) {
          const { error } = await client.from('board_items').upsert(items.map((item) => ({ ...item, board_id: id })))
          if (error) throw error
        }
        let removal = client.from('board_items').delete().eq('board_id', id)
        if (items.length > 0) removal = removal.not('id', 'in', `(${items.map((item) => item.id).join(',')})`)
        const { error } = await removal
        if (error) throw error
      },

      async delete(id) {
        const { error } = await client.from('boards').delete().eq('id', id).select('id').single()
        if (error) throw error
      },

      async publish(id, slug) {
        const { data, error } = await client.rpc('publish_board', { p_board_id: id, ...(slug ? { p_slug: slug } : {}) })
        if (error) throw error
        return data as string
      },

      async unpublish(id) {
        const { error } = await client.rpc('unpublish_board', { p_board_id: id })
        if (error) throw error
      },

      async hide(id) {
        const { error } = await client.rpc('hide_board', { p_board_id: id })
        if (error) throw error
      },

      async restore(id) {
        const { error } = await client.rpc('restore_board', { p_board_id: id })
        if (error) throw error
      },

      async copy(id) {
        const { data, error } = await client.rpc('copy_board', { p_board_id: id })
        if (error) throw error
        return data as string
      },

      async discuss(id, body) {
        const { data, error } = await client.rpc('discuss_board', { p_board_id: id, p_body: body })
        if (error) throw error
        return data as string
      },
    },

    community_invites: {
      async create(data) {
        const token = crypto.randomUUID().replace(/-/g, '').substring(0, 16)
        const { data: row, error } = await client
          .from('community_invites')
          .insert({
            token,
            created_by: data.created_by,
            usage: data.usage ?? 'single_use',
            max_uses: data.max_uses ?? null,
            expires_at: data.expires_at ?? null,
          })
          .select()
          .single()
        if (error) throw error
        return row as CommunityInvite
      },

      async validate(token) {
        const { data, error } = await client
          .from('community_invites')
          .select('*')
          .eq('token', token)
          .single()
        if (error || !data) return null
        const inv = data as CommunityInvite
        if (inv.expires_at && new Date(inv.expires_at) < new Date()) return null
        if (inv.max_uses !== null && inv.use_count >= inv.max_uses) return null
        return inv
      },

      async use(token, _userId) {
        await client.rpc('use_community_invite', { p_token: token })
      },

      async list(createdBy) {
        const { data, error } = await client
          .from('community_invites')
          .select('*')
          .eq('created_by', createdBy)
          .order('created_at', { ascending: false })
        if (error) throw error
        return data as CommunityInvite[]
      },

      async revoke(id) {
        const { error } = await client.from('community_invites').delete().eq('id', id)
        if (error) throw error
      },
    },

    notification_preferences: {
      async get(userId, channelId) {
        const { data } = await client
          .from('notification_preferences')
          .select('*')
          .eq('user_id', userId)
          .eq('channel_id', channelId)
          .maybeSingle()
        return (data as NotificationPreference | null) ?? null
      },

      async set(userId, channelId, level) {
        const { data, error } = await client
          .from('notification_preferences')
          .upsert({ user_id: userId, channel_id: channelId, level })
          .select()
          .single()
        if (error) throw error
        return data as NotificationPreference
      },

      async listForUser(userId) {
        const { data, error } = await client
          .from('notification_preferences')
          .select('*')
          .eq('user_id', userId)
        if (error) throw error
        return data as NotificationPreference[]
      },
    },

    dm_notification_preferences: {
      async get(userId: string, groupId: string) {
        const { data } = await client
          .from('dm_notification_preferences')
          .select('*')
          .eq('user_id', userId)
          .eq('group_id', groupId)
          .maybeSingle()
        return (data as DmNotificationPreference | null) ?? null
      },

      async set(userId: string, groupId: string, muted: boolean) {
        const { error } = await client
          .from('dm_notification_preferences')
          .upsert({ user_id: userId, group_id: groupId, muted })
        if (error) throw error
      },
    },

    integrations: {
      // ── Admin: manage integrations ──────────────────────────────

      async list() {
        const { data, error } = await client.from('integrations').select('*').order('created_at', { ascending: false })
        if (error) throw error
        return data as Integration[]
      },

      async get(id: string) {
        const { data, error } = await client.from('integrations').select('*').eq('id', id).single()
        if (error) throw error
        return data as Integration
      },

      async listConnectable() {
        const { data, error } = await client.rpc('get_connectable_integrations')
        if (error) throw error
        return (data ?? []) as Integration[]
      },

      async create(data) {
        const { data: row, error } = await client
          .from('integrations')
          .insert({
            name: data.name,
            slug: data.slug,
            description: data.description ?? '',
            icon_url: data.icon_url ?? null,
            api_base_url: data.api_base_url,
            api_key: data.api_key ?? '',
            app_url: data.app_url ?? null,
            signing_key: data.signing_key ?? null,
            oauth_client_id: data.oauth_client_id ?? null,
            oauth_trusted: data.oauth_trusted ?? false,
            auth_mode: data.auth_mode,
            data_endpoint: data.data_endpoint,
            default_ttl_seconds: data.default_ttl_seconds ?? 300,
            created_by: data.created_by,
          })
          .select()
          .single()
        if (error) throw error
        return row as Integration
      },

      async update(id, updates) {
        const { data, error } = await client
          .from('integrations')
          .update({ ...updates, updated_at: new Date().toISOString() })
          .eq('id', id)
          .select()
          .single()
        if (error) throw error
        return data as Integration
      },

      async delete(id) {
        const { error } = await client.from('integrations').delete().eq('id', id)
        if (error) throw error
      },

      // ── Admin: manage field schemas ─────────────────────────────

      async listFieldSchemas(integrationId) {
        const { data, error } = await client
          .from('integration_field_schemas')
          .select('*')
          .eq('integration_id', integrationId)
          .order('sort_order')
        if (error) throw error
        return data as IntegrationFieldSchema[]
      },

      async createFieldSchema(data) {
        const { data: row, error } = await client
          .from('integration_field_schemas')
          .insert({
            integration_id: data.integration_id,
            field_key: data.field_key,
            label: data.label,
            field_type: data.field_type,
            default_visibility: data.default_visibility ?? 'public',
            sort_order: data.sort_order ?? 0,
          })
          .select()
          .single()
        if (error) throw error
        return row as IntegrationFieldSchema
      },

      async updateFieldSchema(id, updates) {
        const { data, error } = await client
          .from('integration_field_schemas')
          .update(updates)
          .eq('id', id)
          .select()
          .single()
        if (error) throw error
        return data as IntegrationFieldSchema
      },

      async deleteFieldSchema(id) {
        const { error } = await client.from('integration_field_schemas').delete().eq('id', id)
        if (error) throw error
      },

      // ── User: connect/disconnect ────────────────────────────────

      async listUserIntegrations(userId) {
        const { data, error } = await client
          .from('user_integrations')
          .select('*')
          .eq('user_id', userId)
        if (error) throw error
        return data as UserIntegration[]
      },

      async connect(userId, integrationId, token?) {
        const { data, error } = await client
          .from('user_integrations')
          .upsert({
            user_id: userId,
            integration_id: integrationId,
            connection_token: token ?? null,
            connected_at: new Date().toISOString(),
          }, { onConflict: 'user_id,integration_id' })
          .select()
          .single()
        if (error) throw error
        return data as UserIntegration
      },

      async disconnect(userId, integrationId) {
        const { error } = await client
          .from('user_integrations')
          .delete()
          .eq('user_id', userId)
          .eq('integration_id', integrationId)
        if (error) throw error
      },

      async syncData(userIntegrationId) {
        // Fetch the user integration row. The parent integration config is
        // fetched separately via get_connectable_integrations (a SECURITY
        // DEFINER function excluding signing_key) rather than embedding
        // integrations(*) here — the base integrations table is owner-only
        // for SELECT, so a plain embed would return null for regular members
        // syncing their own connected integration.
        const { data: ui, error: uiErr } = await client
          .from('user_integrations')
          .select('*')
          .eq('id', userIntegrationId)
          .single()
        if (uiErr) throw uiErr

        const userIntegration = ui as UserIntegration
        const { data: integrationRows, error: intErr } = await client
          .rpc('get_connectable_integrations', { p_id: userIntegration.integration_id })
        if (intErr) throw intErr
        const integration = (integrationRows as Integration[] | null)?.[0]
        if (!integration) throw new Error('Integration not found or disabled')
        // external_user_id is intentionally not sent as a query param: the
        // receiving endpoint has no way to verify it belongs to the caller
        // proven by the Bearer token below, so an authenticated caller could
        // substitute another user's id. Integrations that need the mapping
        // must resolve it server-side from their own verified identity data.
        const url = integration.api_base_url.trim().replace(/\/$/, '') + integration.data_endpoint.trim()
        // The request may carry the user's session token: never send it in
        // cleartext or to a non-URL. Plain http is allowed only for localhost
        // during development.
        assertIntegrationUrl(url)

        // Build fetch options based on auth mode
        const fetchOpts: RequestInit = { method: 'GET', headers: {} }
        // Supabase Edge Functions require the project's publishable key as apikey header
        if (integration.api_key) {
          (fetchOpts.headers as Record<string, string>)['apikey'] = integration.api_key
        }
        if (integration.auth_mode === 'token_exchange' && userIntegration.connection_token) {
          (fetchOpts.headers as Record<string, string>)['Authorization'] = `Bearer ${userIntegration.connection_token}`
        } else if (integration.auth_mode === 'same_domain_cookie') {
          // Both Supabase projects share the same JWT secret, so the current
          // session's access_token is accepted by the external API natively.
          // We send it as Bearer rather than relying on cookie propagation,
          // which breaks for cross-origin endpoints (e.g. *.supabase.co).
          const { data: { session } } = await client.auth.getSession()
          if (session?.access_token) {
            (fetchOpts.headers as Record<string, string>)['Authorization'] = `Bearer ${session.access_token}`
          }
        }

        // A slow or unreachable integration must not hang the caller.
        fetchOpts.signal = AbortSignal.timeout(INTEGRATION_FETCH_TIMEOUT_MS)
        const resp = await fetch(url, fetchOpts)
        if (!resp.ok) throw new Error(`Integration API returned ${resp.status}`)
        const syncedData = parseIntegrationPayload(await resp.text())

        // Store synced data
        const { data: updated, error: updateErr } = await client
          .from('user_integrations')
          .update({ synced_data: syncedData, synced_at: new Date().toISOString() })
          .eq('id', userIntegrationId)
          .select()
          .single()
        if (updateErr) throw updateErr
        return updated as UserIntegration
      },

      // ── User: field visibility ──────────────────────────────────

      async getFieldVisibility(userId) {
        const { data, error } = await client
          .from('user_field_visibility')
          .select('*')
          .eq('user_id', userId)
        if (error) throw error
        return data as UserFieldVisibility[]
      },

      async setFieldVisibility(userId, fieldSchemaId, visibility) {
        const { data, error } = await client
          .from('user_field_visibility')
          .upsert({ user_id: userId, field_schema_id: fieldSchemaId, visibility })
          .select()
          .single()
        if (error) throw error
        return data as UserFieldVisibility
      },

      // ── Space requirements ──────────────────────────────────────

      async listSpaceRequirements(serverId) {
        const { data, error } = await client
          .from('space_integration_requirements')
          .select('*')
          .eq('server_id', serverId)
        if (error) throw error
        return data as SpaceIntegrationRequirement[]
      },

      async setSpaceRequirement(data) {
        const { data: row, error } = await client
          .from('space_integration_requirements')
          .upsert({
            server_id: data.server_id,
            integration_id: data.integration_id,
            field_key: data.field_key,
            required: data.required,
          }, { onConflict: 'server_id,integration_id,field_key' })
          .select()
          .single()
        if (error) throw error
        return row as SpaceIntegrationRequirement
      },

      async removeSpaceRequirement(id) {
        const { error } = await client.from('space_integration_requirements').delete().eq('id', id)
        if (error) throw error
      },

      // ── Profile display ─────────────────────────────────────────

      async getPublicUserData(userId) {
        // user_integrations is owner-only (migration 055): it holds per-user
        // credentials and the raw payload. Read through
        // get_public_user_integrations(), which strips secret columns and
        // applies field visibility server-side (hidden → nobody, private →
        // owner only). Parent integration configs come from
        // get_connectable_integrations (054) for the same reason.
        const { data: { session } } = await client.auth.getSession()
        const viewerId = session?.user?.id ?? null
        const isSelf = viewerId === userId

        const { data: rpcRows, error: uiErr } = await client
          .rpc('get_public_user_integrations', { p_user_id: userId })
        if (uiErr) throw uiErr
        // Secret columns (connection_token, external_user_id) are not returned.
        const userIntegrations = (rpcRows ?? []) as UserIntegration[]

        if (!userIntegrations?.length) return []

        const { data: connectable, error: connErr } = await client
          .rpc('get_connectable_integrations')
        if (connErr) throw connErr
        const integrationsById = new Map(
          ((connectable ?? []) as Integration[]).map((i) => [i.id, i]),
        )

        const enrichedIntegrations = userIntegrations
          .map((ui) => {
            const integration = integrationsById.get((ui as UserIntegration).integration_id)
            return integration ? { ...(ui as UserIntegration), integration } : null
          })
          .filter((d): d is UserIntegration & { integration: Integration } => d !== null)

        if (!enrichedIntegrations.length) return []

        // Auto-sync stale integrations — only on the viewer's OWN profile.
        // Syncing someone else's row would send the viewer's session token to
        // that integration and then fail to write (the row isn't theirs).
        if (isSelf) {
          const now = Date.now()
          await Promise.allSettled(
            enrichedIntegrations.map(async (ui) => {
              if (!ui.integration.enabled) return
              const syncedAt = ui.synced_at ? new Date(ui.synced_at).getTime() : 0
              if (now - syncedAt <= ui.integration.default_ttl_seconds * 1000) return
              const refreshed = await this.syncData(ui.id)
              // Re-read through the RPC shape: refreshed.synced_data is the raw payload,
              // which is fine here because the viewer is the owner.
              Object.assign(ui, { synced_data: refreshed.synced_data, synced_at: refreshed.synced_at })
            }),
          )
        }

        // Fetch all field schemas for connected integrations
        const integrationIds = enrichedIntegrations.map((ui) => ui.integration.id)
        const { data: schemas, error: schemaErr } = await client
          .from('integration_field_schemas')
          .select('*')
          .in('integration_id', integrationIds)
          .order('sort_order')
        if (schemaErr) throw schemaErr

        // Fetch user's visibility overrides. The server already filtered the
        // payload; this only labels fields for the UI, so a failure must not
        // silently fall back to "public" — surface it.
        const { data: visOverrides, error: visErr } = await client
          .from('user_field_visibility')
          .select('*')
          .eq('user_id', userId)
        if (visErr) throw visErr

        const visMap = new Map((visOverrides ?? []).map((v) => [v.field_schema_id, v.visibility]))

        return enrichedIntegrations
          .map((ui) => {
            const rec = ui
            if (!rec.integration.enabled) return null
            const fieldSchemas = (schemas as IntegrationFieldSchema[]).filter((s) => s.integration_id === rec.integration.id)
            const fields = fieldSchemas.map((schema) => {
              const visibility = visMap.get(schema.id) ?? schema.default_visibility
              const fieldData = rec.synced_data?.[schema.field_key] as Record<string, unknown> | undefined
              return { ...schema, value: fieldData?.value ?? null, visibility }
            }).filter((f) => isFieldVisibleTo(f.visibility, isSelf))
            return { integration: rec.integration, fields }
          })
          .filter((d): d is NonNullable<typeof d> => d !== null)
      },
    },

    bridge: {
      async validate(token: string) {
        const resp = await fetch(
          `${import.meta.env.VITE_SUPABASE_URL}/functions/v1/auth-bridge`,
          {
            method: 'POST',
            headers: {
              'Content-Type': 'application/json',
              'apikey': import.meta.env.VITE_SUPABASE_ANON_KEY,
            },
            body: JSON.stringify({ action: 'validate', token }),
          },
        )
        const data = await resp.json()
        if (!resp.ok) throw new Error(data.error || 'Bridge validation failed')
        return data
      },

      async completeRegistration(data: { temp_token: string; username: string }) {
        const resp = await fetch(
          `${import.meta.env.VITE_SUPABASE_URL}/functions/v1/auth-bridge`,
          {
            method: 'POST',
            headers: {
              'Content-Type': 'application/json',
              'apikey': import.meta.env.VITE_SUPABASE_ANON_KEY,
            },
            body: JSON.stringify({ action: 'complete', ...data }),
          },
        )
        const result = await resp.json()
        if (!resp.ok) throw new Error(result.error || 'Bridge registration failed')
        return result
      },
    },
  }
}
