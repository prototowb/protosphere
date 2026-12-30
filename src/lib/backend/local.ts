import type { Profile, Server, Channel, ChannelCategory, Member, Message, Attachment, Reaction, Ban, DirectMessageGroup, DirectMessageMember, DirectMessage, Role, UserRole, ChannelRoleOverride, CommunitySettings, AuditLog, Report, Mute, AutomodRule, Poll, PollOption, PollVote, AppEvent, EventRsvp, CommunityInvite, NotificationPreference, DmNotificationPreference, ForumPost, ForumCollaborator, ForumComment, ForumCommentVote, ForumCommentReaction, ForumVote, PageContent, Integration, IntegrationFieldSchema, UserIntegration, UserFieldVisibility, SpaceIntegrationRequirement, Board, BoardItem, BoardSummary, BoardWithItems } from '@/lib/types'
import type { AuthSession, Backend } from './types'
import { canActOnMember, canSanctionMember, hasPermission, resolveEffectivePermissions, serializePermissions, PermissionPresets, Permission, type PermissionBits } from '@/lib/permissions'
import { isMuteActive } from '@/lib/mutes'
import { isFieldVisibleTo } from '@/lib/integrations'
import { isUuid, isValidSlug, publishRequirements } from '@/lib/boards'

const KEYS = {
  users: 'protosphere_users',
  session: 'protosphere_session',
  profiles: 'protosphere_profiles',
  servers: 'protosphere_servers',
  channels: 'protosphere_channels',
  members: 'protosphere_members',
  messages: 'protosphere_messages',
  reactions: 'protosphere_reactions',
  categories: 'protosphere_categories',
  bans: 'protosphere_bans',
  dm_groups: 'protosphere_dm_groups',
  dm_members: 'protosphere_dm_members',
  dm_messages: 'protosphere_dm_messages',
  roles: 'protosphere_roles',
  user_roles: 'protosphere_user_roles',
  channel_overrides: 'protosphere_channel_overrides',
  community: 'protosphere_community',
  audit_log: 'protosphere_audit_log',
  reports: 'protosphere_reports',
  mutes: 'protosphere_mutes',
  automod_rules: 'protosphere_automod_rules',
  polls: 'protosphere_polls',
  poll_options: 'protosphere_poll_options',
  poll_votes: 'protosphere_poll_votes',
  events: 'protosphere_events',
  event_rsvps: 'protosphere_event_rsvps',
  community_invites: 'protosphere_community_invites',
  notification_prefs: 'protosphere_notification_prefs',
  dm_notif_prefs: 'protosphere_dm_notif_prefs',
  integrations: 'protosphere_integrations',
  integration_field_schemas: 'protosphere_integration_field_schemas',
  user_integrations: 'protosphere_user_integrations',
  user_field_visibility: 'protosphere_user_field_visibility',
  space_integration_reqs: 'protosphere_space_integration_reqs',
  boards: 'protosphere_boards',
  board_items: 'protosphere_board_items',
  invite_codes: 'protosphere_invite_codes',
} as const

interface StoredUser {
  id: string
  email: string
  password: string
  username: string
}

function readJson<T>(key: string, fallback: T): T {
  try {
    const raw = localStorage.getItem(key)
    return raw ? JSON.parse(raw) : fallback
  } catch {
    return fallback
  }
}

function writeJson(key: string, value: unknown): void {
  localStorage.setItem(key, JSON.stringify(value))
}

function generateInviteCode(): string {
  return crypto.randomUUID().replace(/-/g, '').slice(0, 12)
}

/** Invite codes by space id. */
const inviteCodes = () => readJson<Record<string, string>>(KEYS.invite_codes, {})
function serverOfCode(code: string): Server {
  const id = Object.entries(inviteCodes()).find(([, c]) => c === code)?.[0]
  const server = readJson<Server[]>(KEYS.servers, []).find((s) => s.id === id)
  if (!server) throw new Error('Invalid invite code')
  return server
}

/** Roles in a space end with the membership, as in the database. */
function removeRolesIn(serverId: string, userId: string) {
  const roleIds = readJson<Role[]>(KEYS.roles, []).filter((r) => r.server_id === serverId).map((r) => r.id)
  writeJson(KEYS.user_roles, readJson<UserRole[]>(KEYS.user_roles, []).filter((ur) => ur.user_id !== userId || !roleIds.includes(ur.role_id)))
}

// ── Moderation ───────────────────────────────────────────────────────────────

const currentUserId = () => readJson<AuthSession | null>(KEYS.session, null)?.user.id ?? ''
const serverOfChannel = (channelId: string) => readJson<Channel[]>(KEYS.channels, []).find((c) => c.id === channelId)?.server_id

/** Whether the signed-in user may kick or mute a member, as in the database (migration 074). */
function maySanction(serverId: string, userId: string, permission: PermissionBits): boolean {
  const members = readJson<Member[]>(KEYS.members, []).filter((m) => m.server_id === serverId)
  const actor = members.find((m) => m.user_id === currentUserId())
  const target = members.find((m) => m.user_id === userId)
  const ownerId = readJson<Server[]>(KEYS.servers, []).find((s) => s.id === serverId)?.owner_id
  if (!actor || !target || !canSanctionMember(ownerId, actor, target)) return false
  const held = readJson<UserRole[]>(KEYS.user_roles, []).filter((ur) => ur.user_id === actor.user_id).map((ur) => ur.role_id)
  const roles = readJson<Role[]>(KEYS.roles, []).filter((r) => r.server_id === serverId && held.includes(r.id))
  return hasPermission(resolveEffectivePermissions(roles, actor.role), permission)
}

function refuseMuted(serverId: string | undefined, userId: string): void {
  if (readJson<Mute[]>(KEYS.mutes, []).some((m) => m.server_id === serverId && m.user_id === userId && isMuteActive(m))) {
    throw new Error('You are muted in this space')
  }
}

// ── Boards ───────────────────────────────────────────────────────────────────

const readBoards = () => readJson<Board[]>(KEYS.boards, [])
const itemsOf = (boardId: string) =>
  readJson<BoardItem[]>(KEYS.board_items, []).filter((i) => i.board_id === boardId).sort((a, b) => a.position - b.position)

/** Same codes as the database, see lib/boards.ts boardErrorMessage(). */
function boardError(code: string, message: string): Error {
  return Object.assign(new Error(message), { code })
}

function findBoard(id: string, status?: Board['status']): Board {
  const board = readBoards().find((b) => b.id === id && (!status || b.status === status))
  if (!board) throw boardError('P0002', 'board not found')
  return board
}

function changeBoard(id: string, updates: Partial<Board>, from?: Board['status']): Board {
  const board: Board = { ...findBoard(id, from), ...updates, updated_at: new Date().toISOString() }
  if (board.status === 'published' && !board.intro.trim()) throw boardError('23514', 'a published board needs an introduction')
  writeJson(KEYS.boards, readBoards().map((b) => (b.id === id ? board : b)))
  return board
}

function requirePublishable(intro: string, items: { note: string }[]): void {
  const [introduction, count, notes] = publishRequirements(intro, items)
  if (!introduction!.met) throw boardError('23514', 'a published board needs an introduction')
  if (!count!.met) throw boardError('23514', 'a published board needs at least two sources')
  if (!notes!.met) throw boardError('23514', 'a published board needs a note on every source')
}

function boardOwner(board: Board): Profile {
  return readJson<Record<string, Profile>>(KEYS.profiles, {})[board.owner_id]!
}

const boardSummary = (board: Board): BoardSummary => ({ ...board, owner: boardOwner(board), item_count: itemsOf(board.id).length })

export function createLocalBackend(): Backend {
  let sessionCallback: ((session: AuthSession | null) => void) | null = null

  function setSession(session: AuthSession | null) {
    if (session) {
      writeJson(KEYS.session, session)
    } else {
      localStorage.removeItem(KEYS.session)
    }
    sessionCallback?.(session)
  }

  const local: Backend = {
    auth: {
      async signInMethods() {
        return { github: false, google: false, emailSignUp: true }
      },

      async login(email: string, password: string) {
        const users = readJson<StoredUser[]>(KEYS.users, [])
        const user = users.find((u) => u.email === email)
        if (!user || user.password !== password) {
          throw new Error('Invalid email or password')
        }
        setSession({
          user: { id: user.id, email: user.email },
          access_token: `local_${user.id}`,
        })
      },

      async register(email: string, password: string, username: string) {
        const users = readJson<StoredUser[]>(KEYS.users, [])

        if (users.some((u) => u.email === email)) {
          throw new Error('Email already registered')
        }
        if (users.some((u) => u.username === username)) {
          throw new Error('Username already taken')
        }

        const isFirstUser = users.length === 0

        const id = crypto.randomUUID()
        const newUser: StoredUser = { id, email, password, username }
        users.push(newUser)
        writeJson(KEYS.users, users)

        // First user becomes community owner
        if (isFirstUser) {
          const stored = readJson<CommunitySettings | null>(KEYS.community, null)
          const now2 = new Date().toISOString()
          const community: CommunitySettings = stored ?? {
            id: 'local', name: 'My Community', description: '', logo_url: null,
            banner_url: null, registration_mode: 'open', rules: '', welcome_message: '',
            setup_complete: false, owner_id: null, home_space_id: null, created_at: now2, updated_at: now2,
          }
          writeJson(KEYS.community, { ...community, owner_id: id, updated_at: now2 })
        }

        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const now = new Date().toISOString()
        profiles[id] = {
          id,
          username,
          display_name: username,
          avatar_url: null,
          status: 'online',
          status_text: '',
          bio: '',
          pronouns: '',
          website: '',
          location: '',
          display_banner_url: null,
          account_status: 'active',
          meta_points: 0,
          profile_page: null,
          onboarding_complete: false,
          created_at: now,
          updated_at: now,
        }
        writeJson(KEYS.profiles, profiles)

        // New accounts join the home space, as in the database (migration 075)
        const community = readJson<CommunitySettings | null>(KEYS.community, null)
        const home = readJson<Server[]>(KEYS.servers, []).find((s) => s.id === community?.home_space_id)
        if (home?.visibility === 'public' && community?.registration_mode === 'open') await local.members.join(home.id, id)

        setSession({
          user: { id, email },
          access_token: `local_${id}`,
        })
        return { needsConfirmation: false }
      },

      async loginWithOAuth(_provider: string) {
        throw new Error('OAuth is not available in local mode. Set up Supabase to use OAuth.')
      },

      async logout() {
        setSession(null)
      },

      async logoutGlobal() {
        // Local mode has no server sessions — same as regular logout
        setSession(null)
      },

      isSignedOutElsewhere() {
        // Local mode has no session shared with other apps.
        return false
      },

      async resetPassword(_email: string) {
        // No-op in local mode
      },

      async updatePassword(_newPassword: string) {
        // No-op in local mode — passwords stored as plaintext for dev only
      },

      init(onSession) {
        sessionCallback = onSession
        const session = readJson<AuthSession | null>(KEYS.session, null)
        onSession(session)
      },
    },

    profiles: {
      async get(id: string) {
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const profile = profiles[id]
        if (!profile) throw new Error('Profile not found')
        return { ...profile, meta_points: profile.meta_points ?? 0 }
      },

      async update(id: string, updates: Partial<Profile>) {
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const profile = profiles[id]
        if (!profile) throw new Error('Profile not found')

        const updated = { ...profile, ...updates, updated_at: new Date().toISOString() }
        profiles[id] = updated
        writeJson(KEYS.profiles, profiles)
        return updated
      },

      async uploadAvatar(_userId: string, file: File) {
        return new Promise<string>((resolve, reject) => {
          const reader = new FileReader()
          reader.onload = () => resolve(reader.result as string)
          reader.onerror = () => reject(new Error('Failed to read file'))
          reader.readAsDataURL(file)
        })
      },

      async getByUsername(username: string) {
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const profile = Object.values(profiles).find((p) => p.username === username)
        if (!profile) throw new Error('Profile not found')
        return { ...profile, meta_points: profile.meta_points ?? 0 }
      },

      async updatePage(userId: string, page: PageContent | null) {
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const profile = profiles[userId]
        if (!profile) throw new Error('Profile not found')
        const updated = { ...profile, profile_page: page, updated_at: new Date().toISOString() }
        profiles[userId] = updated
        writeJson(KEYS.profiles, profiles)
        return updated
      },

      async completeOnboarding(userId: string) {
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const profile = profiles[userId]
        if (!profile) throw new Error('Profile not found')
        profiles[userId] = { ...profile, onboarding_complete: true, updated_at: new Date().toISOString() }
        writeJson(KEYS.profiles, profiles)
      },

      async listPending() {
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        return Object.values(profiles).filter((p) => p.account_status === 'pending')
      },

      async approve(userId: string) {
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const profile = profiles[userId]
        if (profile) {
          profile.account_status = 'active'
          writeJson(KEYS.profiles, profiles)
        }
      },

      async reject(userId: string) {
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        delete profiles[userId]
        writeJson(KEYS.profiles, profiles)
      },

      async search(query: string, excludeUserId: string) {
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const q = query.toLowerCase()
        return Object.values(profiles).filter(
          (p) => p.id !== excludeUserId && (
            p.username.toLowerCase().includes(q) ||
            p.display_name.toLowerCase().includes(q)
          ),
        )
      },
    },

    servers: {
      async list(userId: string) {
        const servers = readJson<Server[]>(KEYS.servers, [])
        const members = readJson<Member[]>(KEYS.members, [])
        const memberServerIds = new Set(
          members.filter((m) => m.user_id === userId).map((m) => m.server_id),
        )
        return servers.filter((s) => memberServerIds.has(s.id))
      },

      async get(id: string) {
        const servers = readJson<Server[]>(KEYS.servers, [])
        const server = servers.find((s) => s.id === id)
        if (!server) throw new Error('Server not found')
        return server
      },

      async create(data, ownerId) {
        const servers = readJson<Server[]>(KEYS.servers, [])
        const members = readJson<Member[]>(KEYS.members, [])

        const server: Server = {
          id: crypto.randomUUID(),
          name: data.name,
          description: data.description ?? '',
          icon_url: data.icon_url ?? null,
          owner_id: ownerId,
          is_public: false,
          member_count: 1,
          visibility: data.visibility ?? 'public',
          space_type: data.space_type ?? 'general',
          sort_order: servers.length,
          created_at: new Date().toISOString(),
        }
        servers.push(server)
        writeJson(KEYS.servers, servers)
        writeJson(KEYS.invite_codes, { ...inviteCodes(), [server.id]: generateInviteCode() })

        // Auto-join owner
        const member: Member = {
          server_id: server.id,
          user_id: ownerId,
          role: 'owner',
          nickname: null,
          joined_at: new Date().toISOString(),
        }
        members.push(member)
        writeJson(KEYS.members, members)

        // Auto-create #general channel
        const channels = readJson<Channel[]>(KEYS.channels, [])
        channels.push({
          id: crypto.randomUUID(),
          server_id: server.id,
          name: 'general',
          description: 'General discussion',
          type: 'text',
          position: 0,
          is_default: true,
          slowmode_seconds: 0,
          category_id: null,
          created_at: new Date().toISOString(),
        })
        writeJson(KEYS.channels, channels)

        // Seed system roles
        const now2 = new Date().toISOString()
        const ownerRoleId = crypto.randomUUID()
        const newRoles: Role[] = [
          { id: ownerRoleId, server_id: server.id, name: 'Owner', color: '#f97316', icon: null, position: 0, permissions: serializePermissions(Permission.ADMINISTRATOR), is_default: false, is_system: true, created_at: now2 },
          { id: crypto.randomUUID(), server_id: server.id, name: 'Admin', color: '#3b82f6', icon: null, position: 10, permissions: serializePermissions(PermissionPresets.ADMIN), is_default: false, is_system: true, created_at: now2 },
          { id: crypto.randomUUID(), server_id: server.id, name: 'Moderator', color: '#a855f7', icon: null, position: 20, permissions: serializePermissions(PermissionPresets.MODERATOR), is_default: false, is_system: true, created_at: now2 },
          { id: crypto.randomUUID(), server_id: server.id, name: 'Member', color: null, icon: null, position: 30, permissions: serializePermissions(PermissionPresets.MEMBER), is_default: true, is_system: true, created_at: now2 },
        ]
        const existingRoles = readJson<Role[]>(KEYS.roles, [])
        writeJson(KEYS.roles, [...existingRoles, ...newRoles])

        // Assign Owner role to the creator
        const existingUserRoles = readJson<UserRole[]>(KEYS.user_roles, [])
        existingUserRoles.push({ user_id: ownerId, role_id: ownerRoleId, assigned_at: now2 })
        writeJson(KEYS.user_roles, existingUserRoles)

        return server
      },

      async update(id, updates) {
        const servers = readJson<Server[]>(KEYS.servers, [])
        const server = servers.find((s) => s.id === id)
        if (!server) throw new Error('Server not found')

        Object.assign(server, updates)
        writeJson(KEYS.servers, servers)
        return server
      },

      async delete(id) {
        let servers = readJson<Server[]>(KEYS.servers, [])
        let members = readJson<Member[]>(KEYS.members, [])
        let channels = readJson<Channel[]>(KEYS.channels, [])

        servers = servers.filter((s) => s.id !== id)
        members = members.filter((m) => m.server_id !== id)
        channels = channels.filter((c) => c.server_id !== id)

        writeJson(KEYS.servers, servers)
        writeJson(KEYS.members, members)
        writeJson(KEYS.channels, channels)
      },

      async getByInviteCode(code) {
        const { id, name, description, icon_url } = serverOfCode(code)
        const member_count = readJson<Member[]>(KEYS.members, []).filter((m) => m.server_id === id).length
        return { id, name, description, icon_url, member_count }
      },

      async getInviteCode(id) {
        return inviteCodes()[id]!
      },

      async joinWithCode(code) {
        const { id } = serverOfCode(code)
        await local.members.join(id, currentUserId())
        return id
      },

      async regenerateInviteCode(id) {
        const servers = readJson<Server[]>(KEYS.servers, [])
        const server = servers.find((s) => s.id === id)
        if (!server) throw new Error('Server not found')

        const code = generateInviteCode()
        writeJson(KEYS.invite_codes, { ...inviteCodes(), [id]: code })
        return code
      },
    },

    channels: {
      async list(serverId: string) {
        const channels = readJson<Channel[]>(KEYS.channels, [])
        return channels
          .filter((c) => c.server_id === serverId)
          .sort((a, b) => a.position - b.position)
      },

      async get(id: string) {
        const channels = readJson<Channel[]>(KEYS.channels, [])
        const channel = channels.find((c) => c.id === id)
        if (!channel) throw new Error('Channel not found')
        return channel
      },

      async create(data) {
        const channels = readJson<Channel[]>(KEYS.channels, [])
        const existing = channels.filter((c) => c.server_id === data.server_id)

        const channel: Channel = {
          id: crypto.randomUUID(),
          server_id: data.server_id,
          name: data.name.toLowerCase().replace(/\s+/g, '-'),
          description: data.description ?? '',
          type: 'text',
          position: existing.length,
          is_default: data.is_default ?? false,
          slowmode_seconds: 0,
          category_id: data.category_id ?? null,
          created_at: new Date().toISOString(),
        }
        channels.push(channel)
        writeJson(KEYS.channels, channels)
        return channel
      },

      async update(id, updates) {
        const channels = readJson<Channel[]>(KEYS.channels, [])
        const channel = channels.find((c) => c.id === id)
        if (!channel) throw new Error('Channel not found')

        Object.assign(channel, updates)
        writeJson(KEYS.channels, channels)
        return channel
      },

      async delete(id) {
        const channels = readJson<Channel[]>(KEYS.channels, [])
        const kept = channels.filter((c) => c.id !== id)
        if (kept.length === channels.length) throw new Error("You can't delete this channel")
        writeJson(KEYS.channels, kept)
      },
    },

    members: {
      async list(serverId: string) {
        const members = readJson<Member[]>(KEYS.members, [])
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const result: (Member & { profile: Profile })[] = []
        for (const m of members) {
          if (m.server_id !== serverId) continue
          const profile = profiles[m.user_id]
          if (profile) result.push({ ...m, profile: { ...profile, meta_points: profile.meta_points ?? 0 } })
        }
        return result
      },

      async getMyRoles(userId: string) {
        const members = readJson<Member[]>(KEYS.members, [])
        return members
          .filter((m) => m.user_id === userId)
          .map((m) => ({ server_id: m.server_id, role: m.role }))
      },

      async join(serverId: string, userId: string) {
        const bans = readJson<Ban[]>(KEYS.bans, [])
        if (bans.some((b) => b.server_id === serverId && b.user_id === userId)) {
          throw new Error('You are banned from this server')
        }
        const members = readJson<Member[]>(KEYS.members, [])
        const existing = members.find(
          (m) => m.server_id === serverId && m.user_id === userId,
        )
        if (existing) return existing

        const member: Member = {
          server_id: serverId,
          user_id: userId,
          role: 'member',
          nickname: null,
          joined_at: new Date().toISOString(),
        }
        members.push(member)
        writeJson(KEYS.members, members)

        // Increment member count
        const servers = readJson<Server[]>(KEYS.servers, [])
        const server = servers.find((s) => s.id === serverId)
        if (server) {
          server.member_count += 1
          writeJson(KEYS.servers, servers)
        }

        // The roles for new members
        const userRoles = readJson<UserRole[]>(KEYS.user_roles, [])
        for (const role of readJson<Role[]>(KEYS.roles, [])) {
          if (role.server_id !== serverId || !role.is_default) continue
          if (userRoles.some((ur) => ur.user_id === userId && ur.role_id === role.id)) continue
          userRoles.push({ user_id: userId, role_id: role.id, assigned_at: new Date().toISOString() })
        }
        writeJson(KEYS.user_roles, userRoles)

        return member
      },

      async leave(serverId: string, userId: string) {
        let members = readJson<Member[]>(KEYS.members, [])
        members = members.filter(
          (m) => !(m.server_id === serverId && m.user_id === userId),
        )
        writeJson(KEYS.members, members)
        removeRolesIn(serverId, userId)

        const servers = readJson<Server[]>(KEYS.servers, [])
        const server = servers.find((s) => s.id === serverId)
        if (server) {
          server.member_count = Math.max(0, server.member_count - 1)
          writeJson(KEYS.servers, servers)
        }
      },

      async kick(serverId: string, userId: string) {
        if (!maySanction(serverId, userId, Permission.KICK_MEMBERS)) throw new Error("You can't remove this person")
        await local.members.leave(serverId, userId)
      },

      async updateRole(serverId: string, userId: string, role) {
        const members = readJson<Member[]>(KEYS.members, [])
        const member = members.find(
          (m) => m.server_id === serverId && m.user_id === userId,
        )
        if (!member) throw new Error('Member not found')

        const updated: Member = { ...member, role }
        Object.assign(member, updated)
        writeJson(KEYS.members, members)
        return updated
      },
    },

    messages: {
      async list(channelId: string, before?: string, limit = 50) {
        const messages = readJson<Message[]>(KEYS.messages, [])
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        let result: (Message & { profile: Profile })[] = []
        for (const m of messages) {
          if (m.channel_id !== channelId) continue
          if (before && m.created_at >= before) continue
          const profile = profiles[m.author_id]
          if (profile) result.push({ ...m, profile })
        }
        // Sort descending to take the latest `limit` messages
        result.sort((a, b) => b.created_at.localeCompare(a.created_at))
        const hasMore = result.length > limit
        if (hasMore) result = result.slice(0, limit)
        result.reverse()
        return { messages: result, hasMore }
      },

      async send(channelId: string, authorId: string, content: string, replyToId?: string | null, attachments: Attachment[] = []) {
        const messages = readJson<Message[]>(KEYS.messages, [])
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const profile = profiles[authorId]
        if (!profile) throw new Error('Profile not found')
        refuseMuted(serverOfChannel(channelId), authorId)

        const message: Message = {
          id: crypto.randomUUID(),
          channel_id: channelId,
          author_id: authorId,
          content,
          edited_at: null,
          reply_to_id: replyToId ?? null,
          attachments,
          is_pinned: false,
          created_at: new Date().toISOString(),
          expires_at: null,
          forum_post_id: null,
        }
        messages.push(message)
        writeJson(KEYS.messages, messages)
        return { ...message, profile }
      },

      async edit(id: string, content: string) {
        const messages = readJson<Message[]>(KEYS.messages, [])
        const message = messages.find((m) => m.id === id)
        if (!message) throw new Error('Message not found')
        message.content = content
        message.edited_at = new Date().toISOString()
        writeJson(KEYS.messages, messages)
        return message
      },

      async delete(id: string) {
        const messages = readJson<Message[]>(KEYS.messages, [])
        const kept = messages.filter((m) => m.id !== id)
        if (kept.length === messages.length) throw new Error("You can't delete this message")
        writeJson(KEYS.messages, kept)
      },

      async pin(id: string) {
        const messages = readJson<Message[]>(KEYS.messages, [])
        const message = messages.find((m) => m.id === id)
        if (!message) throw new Error('Message not found')
        message.is_pinned = true
        writeJson(KEYS.messages, messages)
        return message
      },

      async unpin(id: string) {
        const messages = readJson<Message[]>(KEYS.messages, [])
        const message = messages.find((m) => m.id === id)
        if (!message) throw new Error('Message not found')
        message.is_pinned = false
        writeJson(KEYS.messages, messages)
        return message
      },

      async listPinned(channelId: string) {
        const messages = readJson<Message[]>(KEYS.messages, [])
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const result: (Message & { profile: Profile })[] = []
        for (const m of messages) {
          if (m.channel_id !== channelId || !m.is_pinned) continue
          const profile = profiles[m.author_id]
          if (profile) result.push({ ...m, profile })
        }
        return result
      },

      async upload(file: File, userId: string) {
        const path = `${userId}/${Date.now()}-${file.name}`
        // Local mode: return object URL (in-memory only, not persisted)
        return { path, publicUrl: URL.createObjectURL(file) }
      },

      async search(channelId: string, query: string, limit = 25) {
        const messages = readJson<Message[]>(KEYS.messages, [])
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const lower = query.toLowerCase()
        const result: (Message & { profile: Profile })[] = []
        for (const m of messages) {
          if (m.channel_id !== channelId) continue
          if (!m.content?.toLowerCase().includes(lower)) continue
          const profile = profiles[m.author_id]
          if (profile) result.push({ ...m, profile })
        }
        result.sort((a, b) => b.created_at.localeCompare(a.created_at))
        return result.slice(0, limit)
      },

    },

    categories: {
      async list(serverId: string) {
        const categories = readJson<ChannelCategory[]>(KEYS.categories, [])
        return categories
          .filter((c) => c.server_id === serverId)
          .sort((a, b) => a.position - b.position)
      },

      async create(data) {
        const categories = readJson<ChannelCategory[]>(KEYS.categories, [])
        const existing = categories.filter((c) => c.server_id === data.server_id)
        const category: ChannelCategory = {
          id: crypto.randomUUID(),
          server_id: data.server_id,
          name: data.name.toUpperCase(),
          position: existing.length,
          created_at: new Date().toISOString(),
        }
        categories.push(category)
        writeJson(KEYS.categories, categories)
        return category
      },

      async update(id, updates) {
        const categories = readJson<ChannelCategory[]>(KEYS.categories, [])
        const category = categories.find((c) => c.id === id)
        if (!category) throw new Error('Category not found')
        Object.assign(category, updates)
        writeJson(KEYS.categories, categories)
        return category
      },

      async delete(id) {
        // Unassign channels in this category
        const channels = readJson<Channel[]>(KEYS.channels, [])
        for (const ch of channels) {
          if (ch.category_id === id) ch.category_id = null
        }
        writeJson(KEYS.channels, channels)

        let categories = readJson<ChannelCategory[]>(KEYS.categories, [])
        categories = categories.filter((c) => c.id !== id)
        writeJson(KEYS.categories, categories)
      },
    },

    reactions: {
      async listByChannel(channelId: string) {
        const messages = readJson<Message[]>(KEYS.messages, [])
        const messageIds = new Set(
          messages.filter((m) => m.channel_id === channelId).map((m) => m.id),
        )
        const reactions = readJson<Reaction[]>(KEYS.reactions, [])
        return reactions.filter((r) => messageIds.has(r.message_id))
      },

      async add(messageId: string, userId: string, emoji: string) {
        const reactions = readJson<Reaction[]>(KEYS.reactions, [])
        const existing = reactions.find(
          (r) => r.message_id === messageId && r.user_id === userId && r.emoji === emoji,
        )
        if (existing) return existing
        const reaction: Reaction = {
          message_id: messageId,
          user_id: userId,
          emoji,
          created_at: new Date().toISOString(),
        }
        reactions.push(reaction)
        writeJson(KEYS.reactions, reactions)
        return reaction
      },

      async remove(messageId: string, userId: string, emoji: string) {
        let reactions = readJson<Reaction[]>(KEYS.reactions, [])
        reactions = reactions.filter(
          (r) => !(r.message_id === messageId && r.user_id === userId && r.emoji === emoji),
        )
        writeJson(KEYS.reactions, reactions)
      },
    },

    bans: {
      async list(serverId: string) {
        const bans = readJson<Ban[]>(KEYS.bans, [])
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const result: (Ban & { profile: Profile })[] = []
        for (const b of bans) {
          if (b.server_id !== serverId) continue
          const profile = profiles[b.user_id]
          if (profile) result.push({ ...b, profile })
        }
        return result
      },

      async add(serverId: string, userId: string, bannedBy: string, reason = '') {
        let members = readJson<Member[]>(KEYS.members, [])
        const isTarget = (m: Member) => m.server_id === serverId && m.user_id === userId
        const ownerId = readJson<Server[]>(KEYS.servers, []).find((s) => s.id === serverId)?.owner_id
        if (!canActOnMember(ownerId, bannedBy, members.find(isTarget) ?? { user_id: userId, role: 'member' })) {
          throw new Error("You can't ban this person")
        }
        members = members.filter((m) => !isTarget(m))
        writeJson(KEYS.members, members)
        removeRolesIn(serverId, userId)

        const bans = readJson<Ban[]>(KEYS.bans, [])
        const existing = bans.find((b) => b.server_id === serverId && b.user_id === userId)
        if (existing) return existing

        const ban: Ban = {
          server_id: serverId,
          user_id: userId,
          banned_by: bannedBy,
          reason,
          created_at: new Date().toISOString(),
        }
        bans.push(ban)
        writeJson(KEYS.bans, bans)
        return ban
      },

      async remove(serverId: string, userId: string) {
        const bans = readJson<Ban[]>(KEYS.bans, [])
        const kept = bans.filter((b) => !(b.server_id === serverId && b.user_id === userId))
        if (kept.length === bans.length) throw new Error("You can't lift this ban")
        writeJson(KEYS.bans, kept)
      },

      async check(serverId: string, userId: string) {
        const bans = readJson<Ban[]>(KEYS.bans, [])
        return bans.some((b) => b.server_id === serverId && b.user_id === userId)
      },
    },

    dm: {
      async listGroups(userId: string) {
        const groups = readJson<DirectMessageGroup[]>(KEYS.dm_groups, [])
        const dmMembers = readJson<DirectMessageMember[]>(KEYS.dm_members, [])
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const dmMessages = readJson<DirectMessage[]>(KEYS.dm_messages, [])

        const myGroupIds = new Set(
          dmMembers.filter((m) => m.user_id === userId).map((m) => m.dm_group_id),
        )

        const result = []
        for (const group of groups) {
          if (!myGroupIds.has(group.id)) continue
          const otherMember = dmMembers.find(
            (m) => m.dm_group_id === group.id && m.user_id !== userId,
          )
          if (!otherMember) continue
          const otherUser = profiles[otherMember.user_id]
          if (!otherUser) continue

          const groupMessages = dmMessages
            .filter((m) => m.dm_group_id === group.id)
            .sort((a, b) => a.created_at.localeCompare(b.created_at))
          const lastMessage = groupMessages[groupMessages.length - 1] ?? null

          result.push({ ...group, otherUser, lastMessage })
        }

        return result.sort((a, b) => {
          const aTime = a.lastMessage?.created_at ?? a.created_at
          const bTime = b.lastMessage?.created_at ?? b.created_at
          return bTime.localeCompare(aTime)
        })
      },

      async getOrCreate(userId: string, otherUserId: string) {
        const groups = readJson<DirectMessageGroup[]>(KEYS.dm_groups, [])
        const dmMembers = readJson<DirectMessageMember[]>(KEYS.dm_members, [])

        // Find existing 1:1 group between the two users
        const myGroupIds = new Set(
          dmMembers.filter((m) => m.user_id === userId).map((m) => m.dm_group_id),
        )
        const otherGroupIds = new Set(
          dmMembers.filter((m) => m.user_id === otherUserId).map((m) => m.dm_group_id),
        )
        for (const id of myGroupIds) {
          const group = groups.find((g) => g.id === id && !g.is_group)
          if (group && otherGroupIds.has(id)) return group
        }

        // Create new 1:1 group
        const now = new Date().toISOString()
        const group: DirectMessageGroup = {
          id: crypto.randomUUID(),
          name: null,
          is_group: false,
          created_at: now,
        }
        groups.push(group)
        writeJson(KEYS.dm_groups, groups)

        dmMembers.push(
          { dm_group_id: group.id, user_id: userId, joined_at: now },
          { dm_group_id: group.id, user_id: otherUserId, joined_at: now },
        )
        writeJson(KEYS.dm_members, dmMembers)

        return group
      },

      async listMessages(dmGroupId: string) {
        const messages = readJson<DirectMessage[]>(KEYS.dm_messages, [])
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const result: (DirectMessage & { profile: Profile })[] = []
        for (const m of messages) {
          if (m.dm_group_id !== dmGroupId) continue
          const profile = profiles[m.author_id]
          if (profile) result.push({ ...m, profile })
        }
        return result.sort((a, b) => a.created_at.localeCompare(b.created_at))
      },

      async sendMessage(dmGroupId: string, authorId: string, content: string, replyToId?: string | null) {
        const messages = readJson<DirectMessage[]>(KEYS.dm_messages, [])
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const profile = profiles[authorId]
        if (!profile) throw new Error('Profile not found')

        const message: DirectMessage = {
          id: crypto.randomUUID(),
          dm_group_id: dmGroupId,
          author_id: authorId,
          content,
          edited_at: null,
          reply_to_id: replyToId ?? null,
          attachments: [],
          created_at: new Date().toISOString(),
          expires_at: null,
        }
        messages.push(message)
        writeJson(KEYS.dm_messages, messages)
        return { ...message, profile }
      },

      async editMessage(id: string, content: string) {
        const messages = readJson<DirectMessage[]>(KEYS.dm_messages, [])
        const message = messages.find((m) => m.id === id)
        if (!message) throw new Error('Message not found')
        message.content = content
        message.edited_at = new Date().toISOString()
        writeJson(KEYS.dm_messages, messages)
        return message
      },

      async deleteMessage(id: string) {
        let messages = readJson<DirectMessage[]>(KEYS.dm_messages, [])
        messages = messages.filter((m) => m.id !== id)
        writeJson(KEYS.dm_messages, messages)
      },
    },

    roles: {
      async list(serverId: string) {
        const roles = readJson<Role[]>(KEYS.roles, [])
        return roles.filter((r) => r.server_id === serverId).sort((a, b) => a.position - b.position)
      },

      async create(data) {
        const roles = readJson<Role[]>(KEYS.roles, [])
        const serverRoles = roles.filter((r) => r.server_id === data.server_id)
        const role: Role = {
          id: crypto.randomUUID(),
          server_id: data.server_id,
          name: data.name,
          color: data.color ?? null,
          icon: data.icon ?? null,
          position: data.position ?? serverRoles.length * 10,
          permissions: data.permissions ?? '0',
          is_default: data.is_default ?? false,
          is_system: false,
          created_at: new Date().toISOString(),
        }
        roles.push(role)
        writeJson(KEYS.roles, roles)
        return role
      },

      async update(id, updates) {
        const roles = readJson<Role[]>(KEYS.roles, [])
        const role = roles.find((r) => r.id === id)
        if (!role) throw new Error('Role not found')
        Object.assign(role, updates)
        writeJson(KEYS.roles, roles)
        return role
      },

      async delete(id) {
        // Remove user_roles assignments first
        let userRoles = readJson<UserRole[]>(KEYS.user_roles, [])
        userRoles = userRoles.filter((ur) => ur.role_id !== id)
        writeJson(KEYS.user_roles, userRoles)

        let channelOverrides = readJson<ChannelRoleOverride[]>(KEYS.channel_overrides, [])
        channelOverrides = channelOverrides.filter((co) => co.role_id !== id)
        writeJson(KEYS.channel_overrides, channelOverrides)

        let roles = readJson<Role[]>(KEYS.roles, [])
        roles = roles.filter((r) => r.id !== id)
        writeJson(KEYS.roles, roles)
      },

      async listUserRoles(serverId: string, userId: string) {
        const allRoles = readJson<Role[]>(KEYS.roles, [])
        const userRoles = readJson<UserRole[]>(KEYS.user_roles, [])
        const userRoleIds = new Set(userRoles.filter((ur) => ur.user_id === userId).map((ur) => ur.role_id))
        return allRoles.filter((r) => r.server_id === serverId && userRoleIds.has(r.id))
      },

      async assignRole(userId: string, roleId: string) {
        const userRoles = readJson<UserRole[]>(KEYS.user_roles, [])
        const existing = userRoles.find((ur) => ur.user_id === userId && ur.role_id === roleId)
        if (existing) return existing
        const assignment: UserRole = { user_id: userId, role_id: roleId, assigned_at: new Date().toISOString() }
        userRoles.push(assignment)
        writeJson(KEYS.user_roles, userRoles)
        return assignment
      },

      async removeRole(userId: string, roleId: string) {
        const userRoles = readJson<UserRole[]>(KEYS.user_roles, [])
        const kept = userRoles.filter((ur) => !(ur.user_id === userId && ur.role_id === roleId))
        if (kept.length === userRoles.length) throw new Error("You can't take this role away")
        writeJson(KEYS.user_roles, kept)
      },

      async listChannelOverrides(channelId: string) {
        const overrides = readJson<ChannelRoleOverride[]>(KEYS.channel_overrides, [])
        return overrides.filter((o) => o.channel_id === channelId)
      },

      async setChannelOverride(channelId: string, roleId: string, allow: string, deny: string) {
        const overrides = readJson<ChannelRoleOverride[]>(KEYS.channel_overrides, [])
        const existing = overrides.find((o) => o.channel_id === channelId && o.role_id === roleId)
        if (existing) {
          existing.allow = allow
          existing.deny = deny
          writeJson(KEYS.channel_overrides, overrides)
          return existing
        }
        const override: ChannelRoleOverride = { channel_id: channelId, role_id: roleId, allow, deny }
        overrides.push(override)
        writeJson(KEYS.channel_overrides, overrides)
        return override
      },

      async deleteChannelOverride(channelId: string, roleId: string) {
        let overrides = readJson<ChannelRoleOverride[]>(KEYS.channel_overrides, [])
        overrides = overrides.filter((o) => !(o.channel_id === channelId && o.role_id === roleId))
        writeJson(KEYS.channel_overrides, overrides)
      },
    },

    community: {
      async get() {
        const stored = readJson<CommunitySettings | null>(KEYS.community, null)
        if (stored) return stored
        const defaults: CommunitySettings = {
          id: 'local',
          name: 'My Community',
          description: '',
          logo_url: null,
          banner_url: null,
          registration_mode: 'open',
          rules: '',
          welcome_message: '',
          setup_complete: false,
          owner_id: null,
          home_space_id: null,
          created_at: new Date().toISOString(),
          updated_at: new Date().toISOString(),
        }
        writeJson(KEYS.community, defaults)
        return defaults
      },

      async update(updates) {
        const stored = readJson<CommunitySettings | null>(KEYS.community, null)
        const now = new Date().toISOString()
        const current: CommunitySettings = stored ?? {
          id: 'local', name: 'My Community', description: '', logo_url: null,
          banner_url: null, registration_mode: 'open', rules: '', welcome_message: '',
          setup_complete: false, owner_id: null, home_space_id: null, created_at: now, updated_at: now,
        }
        const updated: CommunitySettings = { ...current, ...updates, updated_at: now }
        writeJson(KEYS.community, updated)
        return updated
      },
    },

    audit_log: {
      async log(serverId, actorId, action, targetType, targetId, details = {}) {
        const logs = readJson<AuditLog[]>(KEYS.audit_log, [])
        const entry: AuditLog = {
          id: crypto.randomUUID(),
          server_id: serverId,
          actor_id: actorId,
          action,
          target_type: targetType,
          target_id: targetId,
          details,
          created_at: new Date().toISOString(),
        }
        logs.push(entry)
        writeJson(KEYS.audit_log, logs)
      },

      async list(serverId, offset = 0, limit = 50) {
        const logs = readJson<AuditLog[]>(KEYS.audit_log, [])
        let filtered = logs
        if (serverId) filtered = filtered.filter((l) => l.server_id === serverId)
        return filtered.sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime()).slice(offset, offset + limit)
      },
    },

    reports: {
      async list(serverId, status, offset = 0, limit = 50) {
        const reports = readJson<Report[]>(KEYS.reports, [])
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        let filtered = reports
        if (serverId) filtered = filtered.filter((r) => r.server_id === serverId)
        if (status) filtered = filtered.filter((r) => r.status === status)
        return filtered.sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime()).slice(offset, offset + limit).map((r) => ({
          ...r,
          reporter_profile: profiles[r.reporter_id] as Profile,
          reviewer_profile: r.reviewed_by ? (profiles[r.reviewed_by] ?? null) : null,
        }))
      },

      async create(data) {
        const reports = readJson<Report[]>(KEYS.reports, [])
        const report: Report = {
          id: crypto.randomUUID(),
          reporter_id: data.reporter_id,
          reported_type: data.reported_type,
          reported_id: data.reported_id,
          server_id: data.server_id ?? null,
          category: data.category,
          description: data.description,
          status: 'pending',
          reviewed_by: null,
          resolution: '',
          created_at: new Date().toISOString(),
          resolved_at: null,
        }
        reports.push(report)
        writeJson(KEYS.reports, reports)
        return report
      },

      async update(id, updates) {
        const reports = readJson<Report[]>(KEYS.reports, [])
        const idx = reports.findIndex((r) => r.id === id)
        if (idx === -1) throw new Error('Report not found')
        const current = reports[idx]!  // Non-null assertion: idx is definitely in range
        const updated: Report = {
          id: current.id,
          reporter_id: current.reporter_id,
          reported_type: current.reported_type,
          reported_id: current.reported_id,
          server_id: current.server_id,
          category: current.category,
          description: current.description,
          status: (updates.status ?? current.status) as 'pending' | 'reviewing' | 'resolved' | 'dismissed',
          reviewed_by: updates.reviewed_by !== undefined ? updates.reviewed_by : current.reviewed_by,
          resolution: updates.resolution ?? current.resolution,
          created_at: current.created_at,
          resolved_at: updates.status === 'resolved' || updates.status === 'dismissed' ? new Date().toISOString() : current.resolved_at,
        }
        reports[idx] = updated
        writeJson(KEYS.reports, reports)
        return updated
      },
    },

    mutes: {
      async list(serverId) {
        const mutes = readJson<Mute[]>(KEYS.mutes, [])
        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        return mutes
          .filter((m) => m.server_id === serverId && (!m.expires_at || new Date(m.expires_at) > new Date()))
          .map((m) => ({
            ...m,
            user_profile: profiles[m.user_id] as Profile,
            muted_by_profile: profiles[m.muted_by] as Profile,
          }))
      },

      async add(serverId, userId, mutedBy, reason = '', expiresAt = null) {
        // Themselves: the word filter, which runs in the author's app.
        if (userId !== mutedBy && !maySanction(serverId, userId, Permission.MUTE_MEMBERS)) {
          throw new Error("You can't mute this person")
        }
        const mutes = readJson<Mute[]>(KEYS.mutes, [])
        const mute: Mute = {
          server_id: serverId,
          user_id: userId,
          muted_by: mutedBy,
          reason,
          expires_at: expiresAt,
          created_at: new Date().toISOString(),
        }
        const idx = mutes.findIndex((m) => m.server_id === serverId && m.user_id === userId)
        if (idx !== -1) mutes[idx] = mute
        else mutes.push(mute)
        writeJson(KEYS.mutes, mutes)
        return mute
      },

      async remove(serverId, userId) {
        const mutes = readJson<Mute[]>(KEYS.mutes, [])
        const filtered = mutes.filter((m) => !(m.server_id === serverId && m.user_id === userId))
        if (filtered.length === mutes.length) throw new Error("You can't unmute this person")
        writeJson(KEYS.mutes, filtered)
      },

      async check(serverId, userId) {
        const mutes = readJson<Mute[]>(KEYS.mutes, [])
        const mute = mutes.find((m) => m.server_id === serverId && m.user_id === userId && (!m.expires_at || new Date(m.expires_at) > new Date()))
        return mute ?? null
      },
    },

    automod_rules: {
      async list(serverId) {
        const rules = readJson<AutomodRule[]>(KEYS.automod_rules, [])
        return rules.filter((r) => r.server_id === serverId).sort((a, b) => a.name.localeCompare(b.name))
      },

      async create(data) {
        const rules = readJson<AutomodRule[]>(KEYS.automod_rules, [])
        const rule: AutomodRule = {
          id: crypto.randomUUID(),
          server_id: data.server_id,
          name: data.name,
          rule_type: data.rule_type,
          config: data.config ?? {},
          action: data.action ?? 'flag',
          enabled: data.enabled ?? true,
          created_at: new Date().toISOString(),
        }
        rules.push(rule)
        writeJson(KEYS.automod_rules, rules)
        return rule
      },

      async update(id, updates) {
        const rules = readJson<AutomodRule[]>(KEYS.automod_rules, [])
        const idx = rules.findIndex((r) => r.id === id)
        if (idx === -1) throw new Error('Rule not found')
        const current = rules[idx]!  // Non-null assertion: idx is definitely in range
        const updated: AutomodRule = {
          id: current.id,
          server_id: current.server_id,
          name: updates.name ?? current.name,
          rule_type: updates.rule_type ?? current.rule_type,
          config: updates.config ?? current.config,
          action: updates.action ?? current.action,
          enabled: updates.enabled ?? current.enabled,
          created_at: current.created_at,
        }
        rules[idx] = updated
        writeJson(KEYS.automod_rules, rules)
        return updated
      },

      async delete(id) {
        const rules = readJson<AutomodRule[]>(KEYS.automod_rules, [])
        const filtered = rules.filter((r) => r.id !== id)
        writeJson(KEYS.automod_rules, filtered)
      },
    },

    forum: {
      async createPost(spaceId, type, title, createdBy, sourceMessageId = null, body = null) {
        refuseMuted(spaceId, createdBy)
        const posts = readJson<ForumPost[]>('protosphere_forum_posts', [])
        const post: ForumPost = {
          id: crypto.randomUUID(),
          space_id: spaceId,
          source_message_id: sourceMessageId,
          type,
          title,
          body: body ?? null,
          content: null,
          vote_score: 0,
          is_deleted: false,
          created_by: createdBy,
          marked_by: null,
          updated_by: null,
          created_at: new Date().toISOString(),
          updated_at: new Date().toISOString(),
        }
        posts.push(post)
        localStorage.setItem('protosphere_forum_posts', JSON.stringify(posts))
        if (sourceMessageId) {
          const messages = readJson<Message[]>(KEYS.messages, [])
          const msg = messages.find((m) => m.id === sourceMessageId)
          if (msg) { msg.expires_at = null; msg.forum_post_id = post.id; localStorage.setItem(KEYS.messages, JSON.stringify(messages)) }
        }
        return post
      },

      async getPost(postId) {
        const posts = readJson<ForumPost[]>('protosphere_forum_posts', [])
        const post = posts.find((p) => p.id === postId)
        if (!post) throw new Error('Forum post not found')
        const profiles = readJson<Record<string, Profile>>('protosphere_profiles', {})
        const messages = readJson<Message[]>(KEYS.messages, [])
        const collabs = readJson<ForumCollaborator[]>('protosphere_forum_collaborators', [])
        const srcMsg = post.source_message_id ? messages.find((m) => m.id === post.source_message_id) ?? null : null
        return {
          ...post,
          created_by_profile: profiles[post.created_by] ?? null,
          source_message: srcMsg ? { ...srcMsg, profile: profiles[srcMsg.author_id] ?? null } : null,
          collaborators: collabs
            .filter((c) => c.post_id === postId)
            .map((c) => ({ ...c, user: profiles[c.user_id] ?? null })),
        } as ForumPost & { created_by_profile: Profile; source_message: (Message & { profile: Profile }) | null; collaborators: (ForumCollaborator & { user: Profile })[] }
      },

      async listBySpace(spaceId) {
        const posts = readJson<ForumPost[]>('protosphere_forum_posts', [])
        const profiles = readJson<Record<string, Profile>>('protosphere_profiles', {})
        return posts
          .filter((p) => p.space_id === spaceId && !p.is_deleted)
          .sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime())
          .map((p) => ({ ...p, created_by_profile: profiles[p.created_by] ?? null })) as (ForumPost & { created_by_profile: Profile })[]
      },

      async deletePost(postId) {
        const posts = readJson<ForumPost[]>('protosphere_forum_posts', [])
        const post = posts.find((p) => p.id === postId)
        if (post && !post.is_deleted) {
          post.is_deleted = true
          localStorage.setItem('protosphere_forum_posts', JSON.stringify(posts))
          const profiles = readJson<Record<string, Profile>>('protosphere_profiles', {})
          if (profiles[post.created_by]) {
            profiles[post.created_by]!.meta_points = Math.max(0, (profiles[post.created_by]!.meta_points ?? 0) - 1)
            writeJson('protosphere_profiles', profiles)
          }
        }
      },

      async updatePageContent(postId, content, updatedBy, title) {
        const posts = readJson<ForumPost[]>('protosphere_forum_posts', [])
        const idx = posts.findIndex((p) => p.id === postId)
        if (idx === -1) throw new Error('Forum post not found')
        const post = posts[idx]!
        const updated = { ...post, content, updated_by: updatedBy, updated_at: new Date().toISOString(), ...(title !== undefined ? { title } : {}) }
        posts[idx] = updated
        localStorage.setItem('protosphere_forum_posts', JSON.stringify(posts))
        return updated
      },

      async addCollaborator(postId, userId, invitedBy) {
        const collabs = readJson<ForumCollaborator[]>('protosphere_forum_collaborators', [])
        const existing = collabs.find((c) => c.post_id === postId && c.user_id === userId)
        if (existing) throw new Error('Already a collaborator')
        const collab: ForumCollaborator = {
          post_id: postId,
          user_id: userId,
          invited_by: invitedBy,
          added_at: new Date().toISOString(),
        }
        collabs.push(collab)
        localStorage.setItem('protosphere_forum_collaborators', JSON.stringify(collabs))
        const profiles = readJson<Record<string, Profile>>('protosphere_profiles', {})
        return { ...collab, user: profiles[userId] ?? null } as ForumCollaborator & { user: Profile }
      },

      async listCollaborators(postId) {
        const collabs = readJson<ForumCollaborator[]>('protosphere_forum_collaborators', [])
        const profiles = readJson<Record<string, Profile>>('protosphere_profiles', {})
        return collabs
          .filter((c) => c.post_id === postId)
          .sort((a, b) => new Date(a.added_at).getTime() - new Date(b.added_at).getTime())
          .map((c) => ({ ...c, user: profiles[c.user_id] ?? null })) as (ForumCollaborator & { user: Profile })[]
      },

      async removeCollaborator(postId, userId) {
        const collabs = readJson<ForumCollaborator[]>('protosphere_forum_collaborators', [])
        localStorage.setItem('protosphere_forum_collaborators', JSON.stringify(collabs.filter((c) => !(c.post_id === postId && c.user_id === userId))))
      },

      async addComment(postId, authorId, content, parentCommentId = null) {
        refuseMuted(readJson<ForumPost[]>('protosphere_forum_posts', []).find((p) => p.id === postId)?.space_id, authorId)
        const comments = readJson<ForumComment[]>('protosphere_forum_comments', [])
        const profiles = readJson<Record<string, Profile>>('protosphere_profiles', {})
        const comment: ForumComment = {
          id: crypto.randomUUID(),
          post_id: postId,
          parent_comment_id: parentCommentId,
          author_id: authorId,
          content,
          vote_score: 1,
          is_deleted: false,
          created_at: new Date().toISOString(),
          edited_at: null,
        }
        comments.push(comment)
        localStorage.setItem('protosphere_forum_comments', JSON.stringify(comments))
        // Auto self-vote
        const votes = readJson<ForumCommentVote[]>('protosphere_forum_comment_votes', [])
        votes.push({ comment_id: comment.id, user_id: authorId, value: 1 })
        writeJson('protosphere_forum_comment_votes', votes)
        // +1 meta_point for the self-vote
        if (profiles[authorId]) {
          profiles[authorId]!.meta_points = (profiles[authorId]!.meta_points ?? 0) + 1
          writeJson('protosphere_profiles', profiles)
        }
        return { ...comment, profile: profiles[authorId] ?? null } as ForumComment & { profile: Profile }
      },

      async deleteComment(commentId, authorId) {
        const comments = readJson<ForumComment[]>('protosphere_forum_comments', [])
        const comment = comments.find((c) => c.id === commentId && c.author_id === authorId)
        if (comment && !comment.is_deleted) {
          comment.is_deleted = true
          writeJson('protosphere_forum_comments', comments)
          const profiles = readJson<Record<string, Profile>>('protosphere_profiles', {})
          if (profiles[authorId]) {
            profiles[authorId]!.meta_points = Math.max(0, (profiles[authorId]!.meta_points ?? 0) - 1)
            writeJson('protosphere_profiles', profiles)
          }
        }
      },

      async editComment(commentId, authorId, content) {
        const comments = readJson<ForumComment[]>('protosphere_forum_comments', [])
        const comment = comments.find((c) => c.id === commentId && c.author_id === authorId)
        if (!comment) throw new Error('Comment not found')
        comment.content = content
        comment.edited_at = new Date().toISOString()
        writeJson('protosphere_forum_comments', comments)
        const profiles = readJson<Record<string, Profile>>('protosphere_profiles', {})
        const profile = profiles[comment.author_id] ?? null
        return { ...comment, profile } as ForumComment & { profile: Profile }
      },

      async listComments(postId) {
        const comments = readJson<ForumComment[]>('protosphere_forum_comments', [])
        const profiles = readJson<Record<string, Profile>>('protosphere_profiles', {})
        return comments
          .filter((c) => c.post_id === postId)
          .sort((a, b) => new Date(a.created_at).getTime() - new Date(b.created_at).getTime())
          .map((c) => ({ ...c, profile: profiles[c.author_id] ?? null })) as (ForumComment & { profile: Profile })[]
      },

      async vote(postId, userId, value) {
        const votes = readJson<ForumVote[]>('protosphere_forum_votes', [])
        const posts = readJson<ForumPost[]>('protosphere_forum_posts', [])
        const profiles = readJson<Record<string, Profile>>('protosphere_profiles', {})
        const post = posts.find((p) => p.id === postId)
        const existing = votes.find((v) => v.post_id === postId && v.user_id === userId)
        const delta = existing ? value - existing.value : value
        if (existing) { existing.value = value } else { votes.push({ post_id: postId, user_id: userId, value }) }
        if (post) {
          post.vote_score += delta
          writeJson('protosphere_forum_posts', posts)
          const author = profiles[post.created_by]
          if (author) { author.meta_points = Math.max(0, (author.meta_points ?? 0) + delta); writeJson('protosphere_profiles', profiles) }
        }
        writeJson('protosphere_forum_votes', votes)
        return { post_id: postId, user_id: userId, value } as ForumVote
      },

      async removeVote(postId, userId) {
        const votes = readJson<ForumVote[]>('protosphere_forum_votes', [])
        const existing = votes.find((v) => v.post_id === postId && v.user_id === userId)
        if (existing) {
          const posts = readJson<ForumPost[]>('protosphere_forum_posts', [])
          const profiles = readJson<Record<string, Profile>>('protosphere_profiles', {})
          const post = posts.find((p) => p.id === postId)
          if (post) {
            post.vote_score -= existing.value
            writeJson('protosphere_forum_posts', posts)
            const author = profiles[post.created_by]
            if (author) { author.meta_points = Math.max(0, (author.meta_points ?? 0) - existing.value); writeJson('protosphere_profiles', profiles) }
          }
          writeJson('protosphere_forum_votes', votes.filter((v) => !(v.post_id === postId && v.user_id === userId)))
        }
      },

      async getUserVote(postId, userId) {
        const votes = readJson<ForumVote[]>('protosphere_forum_votes', [])
        return votes.find((v) => v.post_id === postId && v.user_id === userId) ?? null
      },

      async voteComment(commentId, userId, value) {
        const votes = readJson<ForumCommentVote[]>('protosphere_forum_comment_votes', [])
        const comments = readJson<ForumComment[]>('protosphere_forum_comments', [])
        const profiles = readJson<Record<string, Profile>>('protosphere_profiles', {})
        const idx = votes.findIndex((v) => v.comment_id === commentId && v.user_id === userId)
        const prev = idx !== -1 ? votes[idx]!.value : 0
        const delta = value - prev
        const entry: ForumCommentVote = { comment_id: commentId, user_id: userId, value }
        if (idx !== -1) votes[idx] = entry; else votes.push(entry)
        writeJson('protosphere_forum_comment_votes', votes)
        const c = comments.find((x) => x.id === commentId)
        if (c) {
          c.vote_score += delta
          writeJson('protosphere_forum_comments', comments)
          const author = profiles[c.author_id]
          if (author) { author.meta_points = Math.max(0, (author.meta_points ?? 0) + delta); writeJson('protosphere_profiles', profiles) }
        }
        return entry
      },

      async removeCommentVote(commentId, userId) {
        const votes = readJson<ForumCommentVote[]>('protosphere_forum_comment_votes', [])
        const existing = votes.find((v) => v.comment_id === commentId && v.user_id === userId)
        if (existing) {
          const comments = readJson<ForumComment[]>('protosphere_forum_comments', [])
          const profiles = readJson<Record<string, Profile>>('protosphere_profiles', {})
          const c = comments.find((x) => x.id === commentId)
          if (c) {
            c.vote_score -= existing.value
            writeJson('protosphere_forum_comments', comments)
            const author = profiles[c.author_id]
            if (author) { author.meta_points = Math.max(0, (author.meta_points ?? 0) - existing.value); writeJson('protosphere_profiles', profiles) }
          }
          writeJson('protosphere_forum_comment_votes', votes.filter((v) => !(v.comment_id === commentId && v.user_id === userId)))
        }
      },

      async getUserCommentVotes(postId, userId) {
        const votes = readJson<ForumCommentVote[]>('protosphere_forum_comment_votes', [])
        const comments = readJson<ForumComment[]>('protosphere_forum_comments', [])
        const postCommentIds = new Set(comments.filter((c) => c.post_id === postId).map((c) => c.id))
        return votes.filter((v) => v.user_id === userId && postCommentIds.has(v.comment_id))
      },

      async reactToComment(commentId, userId, emoji) {
        const reactions = readJson<ForumCommentReaction[]>('protosphere_forum_comment_reactions', [])
        const existing = reactions.find((r) => r.comment_id === commentId && r.user_id === userId && r.emoji === emoji)
        if (existing) return existing
        const reaction: ForumCommentReaction = { comment_id: commentId, user_id: userId, emoji, created_at: new Date().toISOString() }
        reactions.push(reaction)
        localStorage.setItem('protosphere_forum_comment_reactions', JSON.stringify(reactions))
        return reaction
      },

      async removeCommentReaction(commentId, userId, emoji) {
        const reactions = readJson<ForumCommentReaction[]>('protosphere_forum_comment_reactions', [])
        localStorage.setItem('protosphere_forum_comment_reactions', JSON.stringify(reactions.filter((r) => !(r.comment_id === commentId && r.user_id === userId && r.emoji === emoji))))
      },

      async listCommentReactions(postId) {
        const reactions = readJson<ForumCommentReaction[]>('protosphere_forum_comment_reactions', [])
        const comments = readJson<ForumComment[]>('protosphere_forum_comments', [])
        const postCommentIds = new Set(comments.filter((c) => c.post_id === postId).map((c) => c.id))
        return reactions.filter((r) => postCommentIds.has(r.comment_id)).sort((a, b) => new Date(a.created_at).getTime() - new Date(b.created_at).getTime())
      },
    },

    polls: {
      async create(channelId, question, optionTexts, createdBy) {
        refuseMuted(serverOfChannel(channelId), createdBy)
        const polls = readJson<Poll[]>(KEYS.polls, [])
        const poll: Poll = {
          id: crypto.randomUUID(),
          channel_id: channelId,
          question,
          created_by: createdBy,
          closed_at: null,
          created_at: new Date().toISOString(),
        }
        polls.push(poll)
        writeJson(KEYS.polls, polls)

        const allOptions = readJson<PollOption[]>(KEYS.poll_options, [])
        const options: PollOption[] = optionTexts.map((text, i) => ({
          id: crypto.randomUUID(),
          poll_id: poll.id,
          text,
          position: i,
        }))
        allOptions.push(...options)
        writeJson(KEYS.poll_options, allOptions)
        return { ...poll, options }
      },

      async vote(pollId, optionId, userId) {
        const votes = readJson<PollVote[]>(KEYS.poll_votes, [])
        const existing = votes.findIndex((v) => v.poll_id === pollId && v.user_id === userId)
        const vote: PollVote = {
          poll_id: pollId,
          user_id: userId,
          option_id: optionId,
          created_at: new Date().toISOString(),
        }
        if (existing !== -1) votes[existing] = vote
        else votes.push(vote)
        writeJson(KEYS.poll_votes, votes)
        return vote
      },

      async getResults(pollId, userId) {
        const polls = readJson<Poll[]>(KEYS.polls, [])
        const poll = polls.find((p) => p.id === pollId)
        if (!poll) throw new Error('Poll not found')
        const allOptions = readJson<PollOption[]>(KEYS.poll_options, [])
        const allVotes = readJson<PollVote[]>(KEYS.poll_votes, [])
        const options = allOptions.filter((o) => o.poll_id === pollId).sort((a, b) => a.position - b.position)
        const votes = allVotes.filter((v) => v.poll_id === pollId)
        const myVote = votes.find((v) => v.user_id === userId)?.option_id ?? null
        return {
          poll,
          options: options.map((o) => ({ ...o, vote_count: votes.filter((v) => v.option_id === o.id).length })),
          myVote,
          total_votes: votes.length,
        }
      },

      async close(pollId) {
        const polls = readJson<Poll[]>(KEYS.polls, [])
        const poll = polls.find((p) => p.id === pollId)
        if (!poll) throw new Error('Poll not found')
        poll.closed_at = new Date().toISOString()
        writeJson(KEYS.polls, polls)
        return poll
      },

      async delete(pollId) {
        const polls = readJson<Poll[]>(KEYS.polls, [])
        const kept = polls.filter((p) => p.id !== pollId)
        if (kept.length === polls.length) throw new Error("You can't delete this poll")
        writeJson(KEYS.polls, kept)
        writeJson(KEYS.poll_options, readJson<PollOption[]>(KEYS.poll_options, []).filter((o) => o.poll_id !== pollId))
        writeJson(KEYS.poll_votes, readJson<PollVote[]>(KEYS.poll_votes, []).filter((v) => v.poll_id !== pollId))
      },

      async listByChannel(channelId, userId) {
        const polls = readJson<Poll[]>(KEYS.polls, [])
        const allOptions = readJson<PollOption[]>(KEYS.poll_options, [])
        const allVotes = readJson<PollVote[]>(KEYS.poll_votes, [])
        return polls
          .filter((p) => p.channel_id === channelId)
          .sort((a, b) => a.created_at.localeCompare(b.created_at))
          .map((poll) => {
            const options = allOptions.filter((o) => o.poll_id === poll.id).sort((a, b) => a.position - b.position)
            const votes = allVotes.filter((v) => v.poll_id === poll.id)
            return {
              poll,
              options: options.map((o) => ({ ...o, vote_count: votes.filter((v) => v.option_id === o.id).length })),
              myVote: votes.find((v) => v.user_id === userId)?.option_id ?? null,
              total_votes: votes.length,
            }
          })
      },
    },

    events: {
      async list(serverId) {
        const events = readJson<AppEvent[]>(KEYS.events, [])
        return events.filter((e) => e.server_id === serverId).sort((a, b) => a.start_at.localeCompare(b.start_at))
      },

      async create(data) {
        const events = readJson<AppEvent[]>(KEYS.events, [])
        const event: AppEvent = {
          id: crypto.randomUUID(),
          server_id: data.server_id,
          channel_id: data.channel_id ?? null,
          title: data.title,
          description: data.description ?? '',
          start_at: data.start_at,
          end_at: data.end_at ?? null,
          created_by: data.created_by,
          created_at: new Date().toISOString(),
        }
        events.push(event)
        writeJson(KEYS.events, events)
        return event
      },

      async rsvp(eventId, userId, status) {
        const rsvps = readJson<EventRsvp[]>(KEYS.event_rsvps, [])
        const existing = rsvps.findIndex((r) => r.event_id === eventId && r.user_id === userId)
        const rsvp: EventRsvp = { event_id: eventId, user_id: userId, status, created_at: new Date().toISOString() }
        if (existing !== -1) rsvps[existing] = rsvp
        else rsvps.push(rsvp)
        writeJson(KEYS.event_rsvps, rsvps)
        return rsvp
      },

      async getRsvps(eventIds) {
        const rsvps = readJson<EventRsvp[]>(KEYS.event_rsvps, [])
        return rsvps.filter((r) => eventIds.includes(r.event_id))
      },

      async delete(eventId) {
        const events = readJson<AppEvent[]>(KEYS.events, [])
        const kept = events.filter((e) => e.id !== eventId)
        if (kept.length === events.length) throw new Error("You can't delete this event")
        writeJson(KEYS.events, kept)
        writeJson(KEYS.event_rsvps, readJson<EventRsvp[]>(KEYS.event_rsvps, []).filter((r) => r.event_id !== eventId))
      },
    },

    // Single-browser mode: everybody is their own administrator, so only the
    // rules about a board's content are repeated here, not the permissions.
    boards: {
      async listPublished() {
        return readBoards()
          .filter((b) => b.status === 'published')
          .sort((a, b) => (b.published_at ?? '').localeCompare(a.published_at ?? ''))
          .map(boardSummary)
      },

      async listOwn(userId) {
        return readBoards()
          .filter((b) => b.owner_id === userId)
          .sort((a, b) => b.updated_at.localeCompare(a.updated_at))
          .map(boardSummary)
      },

      async listHidden() {
        return readBoards().filter((b) => b.status === 'hidden').map(boardSummary)
      },

      async get(idOrSlug) {
        const board = readBoards().find((b) => (isUuid(idOrSlug) ? b.id === idOrSlug : b.slug === idOrSlug))
        if (!board) return null
        return { ...board, owner: boardOwner(board), items: itemsOf(board.id) } satisfies BoardWithItems
      },

      async create({ space_id, title }) {
        const now = new Date().toISOString()
        const board: Board = {
          id: crypto.randomUUID(), space_id, owner_id: currentUserId(), title, intro: '', status: 'private', slug: null,
          copied_from: null, copied_from_title: null, discussion_id: null, published_at: null, created_at: now, updated_at: now,
        }
        writeJson(KEYS.boards, [...readBoards(), board])
        return board
      },

      async update(id, updates) {
        return changeBoard(id, updates)
      },

      async saveItems(id, items) {
        const board = findBoard(id)
        if (board.status === 'published') requirePublishable(board.intro, items)
        const created_at = new Date().toISOString()
        const others = readJson<BoardItem[]>(KEYS.board_items, []).filter((i) => i.board_id !== id)
        writeJson(KEYS.board_items, [...others, ...items.map((item) => ({ ...item, board_id: id, created_at }))])
        changeBoard(id, {})
      },

      async delete(id) {
        findBoard(id)
        writeJson(KEYS.boards, readBoards().filter((b) => b.id !== id))
        writeJson(KEYS.board_items, readJson<BoardItem[]>(KEYS.board_items, []).filter((i) => i.board_id !== id))
      },

      async publish(id, slug) {
        const board = findBoard(id)
        const address = board.slug ?? slug
        if (board.status !== 'private') throw boardError('22023', 'only a private board can be published')
        if (!address || !isValidSlug(address)) throw boardError('23514', 'a board needs an address to be published')
        if (readBoards().some((b) => b.id !== id && b.slug === address)) throw boardError('23505', 'address taken')
        requirePublishable(board.intro, itemsOf(id))
        changeBoard(id, { status: 'published', slug: address, published_at: board.published_at ?? new Date().toISOString() })
        return address
      },

      async unpublish(id) {
        changeBoard(id, { status: 'private' }, 'published')
      },

      async hide(id) {
        changeBoard(id, { status: 'hidden' }, 'published')
      },

      async restore(id) {
        requirePublishable(findBoard(id).intro, itemsOf(id))
        changeBoard(id, { status: 'published' }, 'hidden')
      },

      async copy(id) {
        const original = findBoard(id, 'published')
        const copy: Board = {
          ...(await this.create({ space_id: original.space_id, title: original.title })),
          intro: original.intro, copied_from: original.id, copied_from_title: original.title,
        }
        writeJson(KEYS.boards, readBoards().map((b) => (b.id === copy.id ? copy : b)))
        await this.saveItems(copy.id, itemsOf(id).map((item) => ({ ...item, id: crypto.randomUUID() })))
        return copy.id
      },

      async discuss(id, body) {
        const board = findBoard(id, 'published')
        const posts = readJson<ForumPost[]>('protosphere_forum_posts', [])
        const existing = posts.find((p) => p.id === board.discussion_id && !p.is_deleted)
        if (existing) return existing.id
        refuseMuted(board.space_id, currentUserId())
        const now = new Date().toISOString()
        const post: ForumPost = {
          id: crypto.randomUUID(), space_id: board.space_id, source_message_id: null, type: 'thread', title: board.title, body,
          content: null, vote_score: 0, is_deleted: false, created_by: currentUserId(), marked_by: null, updated_by: null,
          created_at: now, updated_at: now,
        }
        writeJson('protosphere_forum_posts', [...posts, post])
        changeBoard(id, { discussion_id: post.id })
        return post.id
      },
    },

    community_invites: {
      async create(data) {
        const invites = readJson<CommunityInvite[]>(KEYS.community_invites, [])
        const invite: CommunityInvite = {
          id: crypto.randomUUID(),
          token: Math.random().toString(36).substring(2, 18),
          created_by: data.created_by,
          usage: data.usage ?? 'single_use',
          max_uses: data.max_uses ?? (data.usage === 'single_use' ? 1 : null),
          use_count: 0,
          expires_at: data.expires_at ?? null,
          created_at: new Date().toISOString(),
        }
        invites.push(invite)
        writeJson(KEYS.community_invites, invites)
        return invite
      },

      async validate(token) {
        const invites = readJson<CommunityInvite[]>(KEYS.community_invites, [])
        const invite = invites.find((i) => i.token === token)
        if (!invite) return null
        if (invite.expires_at && new Date(invite.expires_at) < new Date()) return null
        if (invite.max_uses !== null && invite.use_count >= invite.max_uses) return null
        return invite
      },

      async use(token, _userId) {
        const invites = readJson<CommunityInvite[]>(KEYS.community_invites, [])
        const invite = invites.find((i) => i.token === token)
        if (invite) {
          invite.use_count++
          writeJson(KEYS.community_invites, invites)
        }
      },

      async list(createdBy) {
        const invites = readJson<CommunityInvite[]>(KEYS.community_invites, [])
        return invites.filter((i) => i.created_by === createdBy)
      },

      async revoke(id) {
        const invites = readJson<CommunityInvite[]>(KEYS.community_invites, [])
        writeJson(KEYS.community_invites, invites.filter((i) => i.id !== id))
      },
    },

    notification_preferences: {
      async get(userId, channelId) {
        const prefs = readJson<NotificationPreference[]>(KEYS.notification_prefs, [])
        return prefs.find((p) => p.user_id === userId && p.channel_id === channelId) ?? null
      },

      async set(userId, channelId, level) {
        const prefs = readJson<NotificationPreference[]>(KEYS.notification_prefs, [])
        const existing = prefs.findIndex((p) => p.user_id === userId && p.channel_id === channelId)
        const pref: NotificationPreference = { user_id: userId, channel_id: channelId, level }
        if (existing !== -1) prefs[existing] = pref
        else prefs.push(pref)
        writeJson(KEYS.notification_prefs, prefs)
        return pref
      },

      async listForUser(userId) {
        const prefs = readJson<NotificationPreference[]>(KEYS.notification_prefs, [])
        return prefs.filter((p) => p.user_id === userId)
      },
    },

    dm_notification_preferences: {
      async get(userId: string, groupId: string) {
        const prefs = readJson<Record<string, boolean>>(KEYS.dm_notif_prefs, {})
        const key = `${userId}:${groupId}`
        if (!(key in prefs)) return null
        return { user_id: userId, group_id: groupId, muted: prefs[key] } as DmNotificationPreference
      },

      async set(userId: string, groupId: string, muted: boolean) {
        const prefs = readJson<Record<string, boolean>>(KEYS.dm_notif_prefs, {})
        prefs[`${userId}:${groupId}`] = muted
        writeJson(KEYS.dm_notif_prefs, prefs)
      },
    },

    integrations: {
      // ── Admin: manage integrations ──────────────────────────────

      async list() {
        return readJson<Integration[]>(KEYS.integrations, [])
      },

      async get(id: string) {
        const all = readJson<Integration[]>(KEYS.integrations, [])
        const found = all.find((i) => i.id === id)
        if (!found) throw new Error('Integration not found')
        return found
      },

      async listConnectable() {
        const all = readJson<Integration[]>(KEYS.integrations, [])
        // Same shape as get_connectable_integrations: no admin-only columns.
        return all
          .filter((i) => i.enabled)
          .map(({ oauth_client_id: _c, oauth_trusted: _t, ...i }) => ({ ...i, signing_key: null }))
      },

      async create(data) {
        const all = readJson<Integration[]>(KEYS.integrations, [])
        const integration: Integration = {
          id: crypto.randomUUID(),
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
          enabled: true,
          created_by: data.created_by,
          created_at: new Date().toISOString(),
          updated_at: new Date().toISOString(),
        }
        all.push(integration)
        writeJson(KEYS.integrations, all)
        return integration
      },

      async update(id, updates) {
        const all = readJson<Integration[]>(KEYS.integrations, [])
        const found = all.find((i) => i.id === id)
        if (!found) throw new Error('Integration not found')
        Object.assign(found, updates, { updated_at: new Date().toISOString() })
        writeJson(KEYS.integrations, all)
        return found
      },

      async delete(id) {
        const all = readJson<Integration[]>(KEYS.integrations, [])
        writeJson(KEYS.integrations, all.filter((i) => i.id !== id))
        // Cascade: remove field schemas, user integrations, space requirements
        const schemas = readJson<IntegrationFieldSchema[]>(KEYS.integration_field_schemas, [])
        writeJson(KEYS.integration_field_schemas, schemas.filter((s) => s.integration_id !== id))
        const uis = readJson<UserIntegration[]>(KEYS.user_integrations, [])
        writeJson(KEYS.user_integrations, uis.filter((u) => u.integration_id !== id))
        const reqs = readJson<SpaceIntegrationRequirement[]>(KEYS.space_integration_reqs, [])
        writeJson(KEYS.space_integration_reqs, reqs.filter((r) => r.integration_id !== id))
      },

      // ── Admin: manage field schemas ─────────────────────────────

      async listFieldSchemas(integrationId) {
        const all = readJson<IntegrationFieldSchema[]>(KEYS.integration_field_schemas, [])
        return all.filter((s) => s.integration_id === integrationId).sort((a, b) => a.sort_order - b.sort_order)
      },

      async createFieldSchema(data) {
        const all = readJson<IntegrationFieldSchema[]>(KEYS.integration_field_schemas, [])
        const schema: IntegrationFieldSchema = {
          id: crypto.randomUUID(),
          integration_id: data.integration_id,
          field_key: data.field_key,
          label: data.label,
          field_type: data.field_type,
          default_visibility: data.default_visibility ?? 'public',
          sort_order: data.sort_order ?? 0,
          created_at: new Date().toISOString(),
        }
        all.push(schema)
        writeJson(KEYS.integration_field_schemas, all)
        return schema
      },

      async updateFieldSchema(id, updates) {
        const all = readJson<IntegrationFieldSchema[]>(KEYS.integration_field_schemas, [])
        const found = all.find((s) => s.id === id)
        if (!found) throw new Error('Field schema not found')
        Object.assign(found, updates)
        writeJson(KEYS.integration_field_schemas, all)
        return found
      },

      async deleteFieldSchema(id) {
        const all = readJson<IntegrationFieldSchema[]>(KEYS.integration_field_schemas, [])
        writeJson(KEYS.integration_field_schemas, all.filter((s) => s.id !== id))
        // Cascade: remove visibility overrides for this field
        const vis = readJson<UserFieldVisibility[]>(KEYS.user_field_visibility, [])
        writeJson(KEYS.user_field_visibility, vis.filter((v) => v.field_schema_id !== id))
      },

      // ── User: connect/disconnect ────────────────────────────────

      async listUserIntegrations(userId) {
        const all = readJson<UserIntegration[]>(KEYS.user_integrations, [])
        return all.filter((u) => u.user_id === userId)
      },

      async connect(userId, integrationId, token?) {
        const all = readJson<UserIntegration[]>(KEYS.user_integrations, [])
        const existing = all.find((u) => u.user_id === userId && u.integration_id === integrationId)
        if (existing) return existing

        // In local mode, generate mock synced data for dev/testing
        const schemas = readJson<IntegrationFieldSchema[]>(KEYS.integration_field_schemas, [])
          .filter((s) => s.integration_id === integrationId)
        const mockData: Record<string, unknown> = {}
        for (const schema of schemas) {
          switch (schema.field_type) {
            case 'number': mockData[schema.field_key] = { label: schema.label, type: 'number', value: Math.floor(Math.random() * 5000) }; break
            case 'text': mockData[schema.field_key] = { label: schema.label, type: 'text', value: 'Sample text' }; break
            case 'badge': mockData[schema.field_key] = { label: schema.label, type: 'badge', value: 'Active' }; break
            case 'progress_bar': mockData[schema.field_key] = { label: schema.label, type: 'progress_bar', value: Math.random() * 100 | 0 }; break
            case 'list': mockData[schema.field_key] = { label: schema.label, type: 'list', value: [{ name: 'Sample Course', progress: 0.65, xp: 1200 }] }; break
            case 'activity_feed': mockData[schema.field_key] = { label: schema.label, type: 'activity_feed', value: [{ text: 'Completed a lesson', at: new Date().toISOString(), xp: 50 }] }; break
          }
        }

        const ui: UserIntegration = {
          id: crypto.randomUUID(),
          user_id: userId,
          integration_id: integrationId,
          external_user_id: null,
          connected_at: new Date().toISOString(),
          synced_data: mockData,
          synced_at: new Date().toISOString(),
          connection_token: token ?? null,
        }
        all.push(ui)
        writeJson(KEYS.user_integrations, all)
        return ui
      },

      async disconnect(userId, integrationId) {
        const all = readJson<UserIntegration[]>(KEYS.user_integrations, [])
        writeJson(KEYS.user_integrations, all.filter((u) => !(u.user_id === userId && u.integration_id === integrationId)))
      },

      async syncData(userIntegrationId) {
        // In local mode, no real external API — just refresh synced_at
        const all = readJson<UserIntegration[]>(KEYS.user_integrations, [])
        const found = all.find((u) => u.id === userIntegrationId)
        if (!found) throw new Error('User integration not found')
        found.synced_at = new Date().toISOString()
        writeJson(KEYS.user_integrations, all)
        return found
      },

      // ── User: field visibility ──────────────────────────────────

      async getFieldVisibility(userId) {
        const all = readJson<UserFieldVisibility[]>(KEYS.user_field_visibility, [])
        return all.filter((v) => v.user_id === userId)
      },

      async setFieldVisibility(userId, fieldSchemaId, visibility) {
        const all = readJson<UserFieldVisibility[]>(KEYS.user_field_visibility, [])
        const existing = all.find((v) => v.user_id === userId && v.field_schema_id === fieldSchemaId)
        if (existing) {
          existing.visibility = visibility
        } else {
          all.push({ user_id: userId, field_schema_id: fieldSchemaId, visibility })
        }
        writeJson(KEYS.user_field_visibility, all)
        return { user_id: userId, field_schema_id: fieldSchemaId, visibility }
      },

      // ── Space requirements ──────────────────────────────────────

      async listSpaceRequirements(serverId) {
        const all = readJson<SpaceIntegrationRequirement[]>(KEYS.space_integration_reqs, [])
        return all.filter((r) => r.server_id === serverId)
      },

      async setSpaceRequirement(data) {
        const all = readJson<SpaceIntegrationRequirement[]>(KEYS.space_integration_reqs, [])
        const existing = all.find((r) => r.server_id === data.server_id && r.integration_id === data.integration_id && r.field_key === data.field_key)
        if (existing) {
          existing.required = data.required
          writeJson(KEYS.space_integration_reqs, all)
          return existing
        }
        const req: SpaceIntegrationRequirement = {
          id: crypto.randomUUID(),
          server_id: data.server_id,
          integration_id: data.integration_id,
          field_key: data.field_key,
          required: data.required,
          created_at: new Date().toISOString(),
        }
        all.push(req)
        writeJson(KEYS.space_integration_reqs, all)
        return req
      },

      async removeSpaceRequirement(id) {
        const all = readJson<SpaceIntegrationRequirement[]>(KEYS.space_integration_reqs, [])
        writeJson(KEYS.space_integration_reqs, all.filter((r) => r.id !== id))
      },

      // ── Profile display ─────────────────────────────────────────

      async getPublicUserData(userId) {
        const viewer = readJson<AuthSession | null>(KEYS.session, null)
        const isSelf = viewer?.user?.id === userId
        const integrations = readJson<Integration[]>(KEYS.integrations, []).filter((i) => i.enabled)
        let userIntegrations = readJson<UserIntegration[]>(KEYS.user_integrations, []).filter((u) => u.user_id === userId)

        // Auto-sync stale integrations
        const now = Date.now()
        for (const ui of userIntegrations) {
          const integration = integrations.find((i) => i.id === ui.integration_id)
          if (!integration) continue
          const syncedAt = ui.synced_at ? new Date(ui.synced_at).getTime() : 0
          if (now - syncedAt > integration.default_ttl_seconds * 1000) {
            try { await this.syncData(ui.id) } catch { /* non-critical */ }
          }
        }
        // Re-read after potential syncs
        userIntegrations = readJson<UserIntegration[]>(KEYS.user_integrations, []).filter((u) => u.user_id === userId)

        const allSchemas = readJson<IntegrationFieldSchema[]>(KEYS.integration_field_schemas, [])
        const visOverrides = readJson<UserFieldVisibility[]>(KEYS.user_field_visibility, []).filter((v) => v.user_id === userId)

        return userIntegrations
          .map((ui) => {
            const integration = integrations.find((i) => i.id === ui.integration_id)
            if (!integration) return null
            const schemas = allSchemas.filter((s) => s.integration_id === integration.id).sort((a, b) => a.sort_order - b.sort_order)
            const fields = schemas.map((schema) => {
              const override = visOverrides.find((v) => v.field_schema_id === schema.id)
              const visibility = override?.visibility ?? schema.default_visibility
              const fieldData = ui.synced_data?.[schema.field_key] as Record<string, unknown> | undefined
              return { ...schema, value: fieldData?.value ?? null, visibility }
            }).filter((f) => isFieldVisibleTo(f.visibility, isSelf))
            return { integration, fields }
          })
          .filter((d): d is NonNullable<typeof d> => d !== null)
      },
    },

    bridge: {
      async validate(token: string) {
        // Local mode: decode JWT payload without signature verification
        let claims: { sub: string; iss: string; email: string; display_name: string }
        try {
          const parts = token.split('.')
          const payloadPart = parts[1]
          if (!payloadPart) throw new Error('no payload')
          claims = JSON.parse(atob(payloadPart))
        } catch {
          throw new Error('Malformed token')
        }

        if (!claims.sub || !claims.iss || !claims.email) {
          throw new Error('Token missing required claims (sub, iss, email)')
        }

        const integrations = readJson<Integration[]>(KEYS.integrations, [])
        const integration = integrations.find((i) => i.slug === claims.iss && i.enabled)
        if (!integration) throw new Error(`Integration '${claims.iss}' not found or disabled`)

        const uis = readJson<UserIntegration[]>(KEYS.user_integrations, [])
        const existing = uis.find(
          (u) => u.integration_id === integration.id && u.external_user_id === claims.sub,
        )

        if (existing) {
          // Already linked — log in
          const users = readJson<StoredUser[]>(KEYS.users, [])
          const user = users.find((u) => u.id === existing.user_id)
          if (!user) throw new Error('Linked user not found')
          setSession({ user: { id: user.id, email: user.email }, access_token: `local_${user.id}` })
          return {
            status: 'logged_in' as const,
            session: { access_token: `local_${user.id}`, refresh_token: '' },
            external_user_id: claims.sub,
          }
        }

        // New user — return claims for onboarding
        const emailPrefix = claims.email.split('@')[0] ?? claims.email
        const suggested = claims.display_name
          ? claims.display_name.toLowerCase().replace(/[^a-z0-9_]/g, '_').slice(0, 32)
          : emailPrefix.replace(/[^a-z0-9_]/gi, '_').toLowerCase().slice(0, 32)

        return {
          status: 'new_user' as const,
          temp_token: token,
          suggested_username: suggested,
          email: claims.email,
          display_name: claims.display_name || '',
          integration_slug: claims.iss,
          external_user_id: claims.sub,
        }
      },

      async completeRegistration(data: { temp_token: string; username: string }) {
        // Decode claims from the original token
        let claims: { sub: string; iss: string; email: string; display_name: string }
        try {
          const parts = data.temp_token.split('.')
          const payloadPart = parts[1]
          if (!payloadPart) throw new Error('no payload')
          claims = JSON.parse(atob(payloadPart))
        } catch {
          throw new Error('Invalid registration token')
        }

        if (!/^[a-zA-Z0-9_]{3,32}$/.test(data.username)) {
          throw new Error('Username must be 3-32 characters, letters/numbers/underscores only')
        }

        const users = readJson<StoredUser[]>(KEYS.users, [])
        if (users.some((u) => u.email === claims.email)) {
          throw new Error('An account with this email already exists. Log in normally and connect the integration from Settings.')
        }
        if (users.some((u) => u.username === data.username)) {
          throw new Error('Username is already taken')
        }

        // Create user + profile (same pattern as register)
        const id = crypto.randomUUID()
        const password = crypto.randomUUID()
        users.push({ id, email: claims.email, password, username: data.username })
        writeJson(KEYS.users, users)

        const profiles = readJson<Record<string, Profile>>(KEYS.profiles, {})
        const now = new Date().toISOString()
        profiles[id] = {
          id,
          username: data.username,
          display_name: claims.display_name || data.username,
          avatar_url: null,
          status: 'online',
          status_text: '',
          bio: '',
          pronouns: '',
          website: '',
          location: '',
          display_banner_url: null,
          account_status: 'active',
          meta_points: 0,
          profile_page: null,
          onboarding_complete: false,
          created_at: now,
          updated_at: now,
        }
        writeJson(KEYS.profiles, profiles)

        // Link integration
        const integrations = readJson<Integration[]>(KEYS.integrations, [])
        const integration = integrations.find((i) => i.slug === claims.iss)
        if (integration) {
          const uis = readJson<UserIntegration[]>(KEYS.user_integrations, [])
          uis.push({
            id: crypto.randomUUID(),
            user_id: id,
            integration_id: integration.id,
            external_user_id: claims.sub,
            connected_at: now,
            synced_data: null,
            synced_at: null,
            connection_token: null,
          })
          writeJson(KEYS.user_integrations, uis)
        }

        setSession({ user: { id, email: claims.email }, access_token: `local_${id}` })
        return { session: { access_token: `local_${id}`, refresh_token: '' }, external_user_id: claims.sub }
      },
    },
  }
  return local
}
