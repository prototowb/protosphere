/**
 * Backend contract tests — run against the local backend.
 *
 * Extension path for Supabase: create a `makeSupabaseBackend()` factory that
 * accepts a test DB connection (e.g. via a local Supabase instance at
 * VITE_SUPABASE_URL=http://127.0.0.1:54321), then call
 * `describeBackendContract(makeSupabaseBackend(), 'supabase')` in a second
 * describe block. Mark with `describe.skip` until CI has a Supabase fixture.
 */
import { describe, it, expect, beforeEach, vi } from 'vitest'
import { createLocalBackend } from '@/lib/backend/local'
import type { Backend } from '@/lib/backend/types'

// happy-dom ships localStorage; clear it before each test for isolation
beforeEach(() => {
  localStorage.clear()
  vi.restoreAllMocks()
})

function makeBackend(): Backend {
  return createLocalBackend()
}

// ── Shared contract suite ──────────────────────────────────────────────────────

function describeBackendContract(label: string, getBackend: () => Backend) {
  describe(`Backend contract — ${label}`, () => {
    // ── auth ────────────────────────────────────────────────────────────────

    describe('auth.register', () => {
      it('creates a user and returns needsConfirmation: false', async () => {
        const b = getBackend()
        const result = await b.auth.register('a@b.com', 'pass123', 'alice')
        expect(result).toEqual({ needsConfirmation: false })
      })

      it('new accounts join the home space, if it is public and registration is open', async () => {
        const b = getBackend()
        await b.auth.register('owner@b.com', 'pass', 'owner')
        const space = await b.servers.create({ name: 'Home' }, (await b.profiles.getByUsername('owner')).id)
        const names = async () => (await b.members.list(space.id)).map((m) => m.profile.username).sort()

        await b.auth.register('a@b.com', 'pass', 'early')
        expect(await names()).toEqual(['owner'])
        await b.community.update({ home_space_id: space.id })
        await b.auth.register('b@b.com', 'pass', 'newcomer')
        expect(await names()).toEqual(['newcomer', 'owner'])
        await b.community.update({ registration_mode: 'closed' })
        await b.auth.register('c@b.com', 'pass', 'late')
        expect(await names()).toEqual(['newcomer', 'owner'])
      })

      it('throws on duplicate email', async () => {
        const b = getBackend()
        await b.auth.register('a@b.com', 'pass', 'alice')
        await expect(b.auth.register('a@b.com', 'pass2', 'bob')).rejects.toThrow()
      })

      it('throws on duplicate username', async () => {
        const b = getBackend()
        await b.auth.register('a@b.com', 'pass', 'alice')
        await expect(b.auth.register('b@b.com', 'pass', 'alice')).rejects.toThrow()
      })
    })

    describe('auth.isSignedOutElsewhere', () => {
      it('is false for a fresh session', async () => {
        const b = getBackend()
        await b.auth.register('a@b.com', 'pass123', 'alice')
        expect(b.auth.isSignedOutElsewhere()).toBe(false)
      })
    })

    describe('auth.login', () => {
      it('succeeds with correct credentials', async () => {
        const b = getBackend()
        await b.auth.register('a@b.com', 'pass123', 'alice')
        await b.auth.logout()
        await expect(b.auth.login('a@b.com', 'pass123')).resolves.toBeUndefined()
      })

      it('throws on wrong password', async () => {
        const b = getBackend()
        await b.auth.register('a@b.com', 'pass123', 'alice')
        await expect(b.auth.login('a@b.com', 'wrongpass')).rejects.toThrow()
      })

      it('throws on unknown email', async () => {
        const b = getBackend()
        await expect(b.auth.login('unknown@b.com', 'pass')).rejects.toThrow()
      })
    })

    describe('auth.logout', () => {
      it('does not throw when called while logged out', async () => {
        const b = getBackend()
        await expect(b.auth.logout()).resolves.toBeUndefined()
      })
    })

    describe('auth.init', () => {
      it('fires callback with null when no session exists', () => {
        const b = getBackend()
        const onSession = vi.fn()
        b.auth.init(onSession)
        expect(onSession).toHaveBeenCalledWith(null)
      })

      it('fires callback with session after register', async () => {
        const b = getBackend()
        const onSession = vi.fn()
        b.auth.init(onSession)
        onSession.mockClear()
        await b.auth.register('a@b.com', 'pass', 'alice')
        expect(onSession).toHaveBeenCalledWith(
          expect.objectContaining({ user: expect.objectContaining({ email: 'a@b.com' }) }),
        )
      })
    })

    // ── community ────────────────────────────────────────────────────────────

    describe('community.get', () => {
      it('returns a community settings object', async () => {
        const b = getBackend()
        const community = await b.community.get()
        expect(community).toHaveProperty('id')
        expect(community).toHaveProperty('name')
        expect(community).toHaveProperty('registration_mode')
      })
    })

    describe('community.update', () => {
      it('updates the community name', async () => {
        const b = getBackend()
        const updated = await b.community.update({ name: 'New Name' })
        expect(updated.name).toBe('New Name')
      })

      it('persists changes across calls', async () => {
        const b = getBackend()
        await b.community.update({ name: 'Persistent Name' })
        const fetched = await b.community.get()
        expect(fetched.name).toBe('Persistent Name')
      })

      it('first registered user becomes community owner', async () => {
        const b = getBackend()
        await b.auth.register('owner@b.com', 'pass', 'owner')
        const community = await b.community.get()
        expect(community.owner_id).toBeTruthy()
      })
    })

    // ── community_invites ────────────────────────────────────────────────────

    describe('community_invites', () => {
      let b: Backend
      let creatorId: string

      beforeEach(async () => {
        b = getBackend()
        await b.auth.register('admin@b.com', 'pass', 'admin')
        const community = await b.community.get()
        creatorId = community.owner_id ?? 'fallback-id'
      })

      it('create returns an invite with a token', async () => {
        const invite = await b.community_invites.create({ created_by: creatorId, usage: 'single_use' })
        expect(invite).toHaveProperty('token')
        expect(invite.token.length).toBeGreaterThan(0)
      })

      it('validate returns the invite for a valid token', async () => {
        const invite = await b.community_invites.create({ created_by: creatorId, usage: 'single_use' })
        const found = await b.community_invites.validate(invite.token)
        expect(found?.token).toBe(invite.token)
      })

      it('validate returns null for an unknown token', async () => {
        const found = await b.community_invites.validate('nonexistent-token')
        expect(found).toBeNull()
      })

      it('list returns created invites for the creator', async () => {
        await b.community_invites.create({ created_by: creatorId, usage: 'single_use' })
        const list = await b.community_invites.list(creatorId)
        expect(list.length).toBeGreaterThan(0)
      })

      it('revoke makes the invite unavailable', async () => {
        const invite = await b.community_invites.create({ created_by: creatorId, usage: 'single_use' })
        await b.community_invites.revoke(invite.id)
        const list = await b.community_invites.list(creatorId)
        expect(list.find((i) => i.id === invite.id)).toBeUndefined()
      })

      it('use marks a single_use invite as consumed (validate returns null after use)', async () => {
        const invite = await b.community_invites.create({ created_by: creatorId, usage: 'single_use' })
        await b.auth.register('member@b.com', 'pass', 'member')
        const memberCommunity = await b.community.get()
        const memberId = memberCommunity.owner_id ?? 'member-id'
        await b.community_invites.use(invite.token, memberId)
        const revalidated = await b.community_invites.validate(invite.token)
        expect(revalidated).toBeNull()
      })
    })

    // ── profiles ─────────────────────────────────────────────────────────────

    describe('profiles', () => {
      let b: Backend
      let userId: string

      beforeEach(async () => {
        b = getBackend()
        await b.auth.register('alice@b.com', 'pass', 'alice')
        const community = await b.community.get()
        userId = community.owner_id!
      })

      it('get returns a profile for a registered user', async () => {
        const profile = await b.profiles.get(userId)
        expect(profile).toHaveProperty('id', userId)
        expect(profile.username).toBe('alice')
      })

      it('throws when getting a non-existent profile', async () => {
        await expect(b.profiles.get('nonexistent-id')).rejects.toThrow()
      })

      it('update persists changes', async () => {
        const updated = await b.profiles.update(userId, { bio: 'Hello world' })
        expect(updated.bio).toBe('Hello world')
        const fetched = await b.profiles.get(userId)
        expect(fetched.bio).toBe('Hello world')
      })

      it('search finds profiles by username substring', async () => {
        const results = await b.profiles.search('ali', 'other-user')
        expect(results.some((p) => p.username === 'alice')).toBe(true)
      })

      it('search excludes the given userId', async () => {
        const results = await b.profiles.search('alice', userId)
        expect(results.find((p) => p.id === userId)).toBeUndefined()
      })

      it('getByUsername returns the correct profile', async () => {
        const profile = await b.profiles.getByUsername('alice')
        expect(profile.id).toBe(userId)
      })
    })

    // ── servers ───────────────────────────────────────────────────────────────

    describe('servers', () => {
      let b: Backend
      let ownerId: string

      beforeEach(async () => {
        b = getBackend()
        await b.auth.register('owner@b.com', 'pass', 'owner')
        const community = await b.community.get()
        ownerId = community.owner_id!
      })

      it('create returns a server with a name and invite code', async () => {
        const server = await b.servers.create({ name: 'Test Space' }, ownerId)
        expect(server.name).toBe('Test Space')
        expect(await b.servers.getInviteCode(server.id)).toBeTruthy()
        expect(server.owner_id).toBe(ownerId)
      })

      it('create auto-creates a #general channel', async () => {
        const server = await b.servers.create({ name: 'Test Space' }, ownerId)
        const channels = await b.channels.list(server.id)
        expect(channels.some((c) => c.name === 'general')).toBe(true)
      })

      it('create auto-joins the owner as a member', async () => {
        const server = await b.servers.create({ name: 'Test Space' }, ownerId)
        const members = await b.members.list(server.id)
        expect(members.some((m) => m.user_id === ownerId)).toBe(true)
      })

      it('list returns only servers the user belongs to', async () => {
        await b.servers.create({ name: 'Mine' }, ownerId)
        const servers = await b.servers.list(ownerId)
        expect(servers.length).toBe(1)
        expect(servers[0].name).toBe('Mine')
      })

      it('get returns the server by id', async () => {
        const created = await b.servers.create({ name: 'FindMe' }, ownerId)
        const fetched = await b.servers.get(created.id)
        expect(fetched.name).toBe('FindMe')
      })

      it('update changes the server name', async () => {
        const server = await b.servers.create({ name: 'Old Name' }, ownerId)
        await b.servers.update(server.id, { name: 'New Name' })
        const fetched = await b.servers.get(server.id)
        expect(fetched.name).toBe('New Name')
      })

      it('delete removes the server from list', async () => {
        const server = await b.servers.create({ name: 'Doomed' }, ownerId)
        await b.servers.delete(server.id)
        const servers = await b.servers.list(ownerId)
        expect(servers.find((s) => s.id === server.id)).toBeUndefined()
      })

      it('getByInviteCode returns the server', async () => {
        const server = await b.servers.create({ name: 'Invite Test' }, ownerId)
        const found = await b.servers.getByInviteCode(await b.servers.getInviteCode(server.id))
        expect(found).toEqual({ id: server.id, name: 'Invite Test', description: '', icon_url: null, member_count: 1 })
        await expect(b.servers.getByInviteCode('unknown')).rejects.toThrow()
      })

      it('joinWithCode adds the signed-in user', async () => {
        const server = await b.servers.create({ name: 'Join Test', visibility: 'private' }, ownerId)
        const code = await b.servers.getInviteCode(server.id)
        await b.auth.register('guest@b.com', 'pass', 'guest')
        expect(await b.servers.joinWithCode(code)).toBe(server.id)
        expect((await b.members.list(server.id)).map((m) => m.profile.username).sort()).toEqual(['guest', 'owner'])
        await expect(b.servers.joinWithCode('unknown')).rejects.toThrow()
      })

      it('regenerateInviteCode returns a new code', async () => {
        const server = await b.servers.create({ name: 'Regen' }, ownerId)
        const oldCode = await b.servers.getInviteCode(server.id)
        const newCode = await b.servers.regenerateInviteCode(server.id)
        expect(newCode).not.toBe(oldCode)
        expect(await b.servers.getInviteCode(server.id)).toBe(newCode)
        await expect(b.servers.getByInviteCode(oldCode)).rejects.toThrow()
      })
    })

    // ── channels ──────────────────────────────────────────────────────────────

    describe('channels', () => {
      let b: Backend
      let ownerId: string
      let serverId: string

      beforeEach(async () => {
        b = getBackend()
        await b.auth.register('owner@b.com', 'pass', 'owner')
        const community = await b.community.get()
        ownerId = community.owner_id!
        const server = await b.servers.create({ name: 'Test Space' }, ownerId)
        serverId = server.id
      })

      it('list returns channels for the server (at least #general)', async () => {
        const channels = await b.channels.list(serverId)
        expect(channels.length).toBeGreaterThan(0)
      })

      it('create adds a channel and slugifies the name', async () => {
        const ch = await b.channels.create({ server_id: serverId, name: 'Hello World' })
        expect(ch.name).toBe('hello-world')
        expect(ch.server_id).toBe(serverId)
      })

      it('get returns the channel by id', async () => {
        const ch = await b.channels.create({ server_id: serverId, name: 'test' })
        const fetched = await b.channels.get(ch.id)
        expect(fetched.id).toBe(ch.id)
      })

      it('update changes channel description', async () => {
        const ch = await b.channels.create({ server_id: serverId, name: 'desc-test' })
        await b.channels.update(ch.id, { description: 'Updated desc' })
        const fetched = await b.channels.get(ch.id)
        expect(fetched.description).toBe('Updated desc')
      })

      it('delete removes the channel', async () => {
        const ch = await b.channels.create({ server_id: serverId, name: 'delete-me' })
        await b.channels.delete(ch.id)
        await expect(b.channels.delete(ch.id)).rejects.toThrow()
        await expect(b.channels.get(ch.id)).rejects.toThrow()
      })
    })

    // ── members ───────────────────────────────────────────────────────────────

    describe('members', () => {
      let b: Backend
      let ownerId: string
      let memberId: string
      let serverId: string

      beforeEach(async () => {
        b = getBackend()
        await b.auth.register('owner@b.com', 'pass', 'owner')
        const community = await b.community.get()
        ownerId = community.owner_id!
        const server = await b.servers.create({ name: 'Test Space' }, ownerId)
        serverId = server.id

        await b.auth.register('member@b.com', 'pass', 'member')
        // register sets the session — grab the second user's id from profile search
        const results = await b.profiles.search('member', ownerId)
        memberId = results[0].id
      })

      it('list returns members with profiles', async () => {
        const members = await b.members.list(serverId)
        expect(members.length).toBeGreaterThan(0)
        expect(members[0]).toHaveProperty('profile')
      })

      it('join adds the user to the server', async () => {
        await b.members.join(serverId, memberId)
        const members = await b.members.list(serverId)
        expect(members.some((m) => m.user_id === memberId)).toBe(true)
      })

      it('join is idempotent (no error on re-join)', async () => {
        await b.members.join(serverId, memberId)
        await expect(b.members.join(serverId, memberId)).resolves.not.toThrow()
      })

      it('leave removes the user from the server', async () => {
        await b.members.join(serverId, memberId)
        await b.members.leave(serverId, memberId)
        const members = await b.members.list(serverId)
        expect(members.find((m) => m.user_id === memberId)).toBeUndefined()
      })

      it('kick: moderators remove plain members, members nobody, and nobody the owner', async () => {
        await b.auth.register('mod@b.com', 'pass', 'mod')
        const modId = (await b.profiles.getByUsername('mod')).id
        for (const id of [memberId, modId]) await b.members.join(serverId, id)
        const usernames = async () => (await b.members.list(serverId)).map((m) => m.profile.username).sort()

        await expect(b.members.kick(serverId, memberId)).rejects.toThrow()
        await b.members.updateRole(serverId, modId, 'moderator')
        await expect(b.members.kick(serverId, ownerId)).rejects.toThrow()
        expect(await usernames()).toEqual(['member', 'mod', 'owner'])
        await b.members.kick(serverId, memberId)
        expect(await usernames()).toEqual(['mod', 'owner'])
        await expect(b.members.kick(serverId, memberId)).rejects.toThrow()
      })
    })

    // ── roles ───────────────────────────────────────────────────────────────

    describe('roles', () => {
      it('gives a role and takes it away; what is not there cannot be taken', async () => {
        const b = getBackend()
        for (const name of ['guest', 'owner']) await b.auth.register(`${name}@b.com`, 'pass', name)
        const guestId = (await b.profiles.getByUsername('guest')).id
        const space = await b.servers.create({ name: 'Roles' }, (await b.profiles.getByUsername('owner')).id)
        await b.members.join(space.id, guestId)
        const role = await b.roles.create({ server_id: space.id, name: 'Publisher', permissions: '1' })
        const names = async () => (await b.roles.listUserRoles(space.id, guestId)).map((r) => r.name)

        await b.roles.assignRole(guestId, role.id)
        expect(await names()).toContain('Publisher')
        await b.roles.removeRole(guestId, role.id)
        expect(await names()).not.toContain('Publisher')
        await expect(b.roles.removeRole(guestId, role.id)).rejects.toThrow()
      })

      it('new members get every role for new members, others keep what they have', async () => {
        const b = getBackend()
        for (const name of ['early', 'late', 'owner']) await b.auth.register(`${name}@b.com`, 'pass', name)
        const [early, late, owner] = await Promise.all(['early', 'late', 'owner'].map(async (n) => (await b.profiles.getByUsername(n)).id))
        const space = await b.servers.create({ name: 'Roles' }, owner!)
        const names = async (id: string) => (await b.roles.listUserRoles(space.id, id)).map((r) => r.name).sort()
        await b.members.join(space.id, early!)
        await b.roles.create({ server_id: space.id, name: 'Newcomer', permissions: '0', is_default: true })
        await b.roles.create({ server_id: space.id, name: 'Other', permissions: '0' })
        await b.members.join(space.id, late!)
        expect(await names(early!)).toEqual(['Member'])
        expect(await names(late!)).toEqual(['Member', 'Newcomer'])
      })
    })

    // ── polls and events ────────────────────────────────────────────────────

    describe('polls and events', () => {
      let b: Backend, me: string, spaceId: string, channelId: string

      beforeEach(async () => {
        b = getBackend()
        await b.auth.register('me@b.com', 'pass', 'me')
        me = (await b.profiles.getByUsername('me')).id
        spaceId = (await b.servers.create({ name: 'Polls' }, me)).id
        channelId = (await b.channels.list(spaceId))[0]!.id
      })

      it('the list of polls says what each person voted for', async () => {
        const poll = await b.polls.create(channelId, 'Tea?', ['yes', 'no'], me)
        await b.polls.vote(poll.id, poll.options[0]!.id, me)
        await b.polls.vote(poll.id, poll.options[1]!.id, me)
        expect((await b.polls.listByChannel(channelId, me))[0]).toMatchObject({ myVote: poll.options[1]!.id, total_votes: 1 })
        expect((await b.polls.listByChannel(channelId, 'somebody-else'))[0]).toMatchObject({ myVote: null, total_votes: 1 })
      })

      it('deletes a poll with its votes, and only one that is there', async () => {
        const [gone, kept] = [await b.polls.create(channelId, 'a', ['1', '2'], me), await b.polls.create(channelId, 'b', ['1', '2'], me)]
        await b.polls.delete(gone.id)
        expect((await b.polls.listByChannel(channelId, me)).map((p) => [p.poll.id, p.options.length])).toEqual([[kept.id, 2]])
        await expect(b.polls.delete(gone.id)).rejects.toThrow()
      })

      it('lists the replies of several events, and deletes an event with them', async () => {
        const event = (title: string) => b.events.create({ server_id: spaceId, title, start_at: '2027-01-01T00:00:00Z', created_by: me })
        const [one, two] = [await event('one'), await event('two')]
        for (const e of [one, two]) await b.events.rsvp(e.id, me, 'going')
        const replies = async () => (await b.events.getRsvps([one.id, two.id])).map((r) => r.event_id).sort()
        expect(await replies()).toEqual([one.id, two.id].sort())
        await b.events.delete(one.id)
        expect((await b.events.list(spaceId)).map((e) => e.title)).toEqual(['two'])
        expect(await replies()).toEqual([two.id])
        await expect(b.events.delete(one.id)).rejects.toThrow()
      })
    })

    // ── bans ────────────────────────────────────────────────────────────────

    describe('bans', () => {
      let b: Backend
      const id: Record<string, string> = {}

      beforeEach(async () => {
        b = getBackend()
        for (const name of ['guest', 'admin', 'owner']) {
          await b.auth.register(`${name}@b.com`, 'pass', name)
          id[name] = (await b.profiles.getByUsername(name)).id
        }
        id.space = (await b.servers.create({ name: 'Bans' }, id.owner!)).id
        for (const name of ['guest', 'admin']) await b.members.join(id.space, id[name]!)
        await b.members.updateRole(id.space, id.admin!, 'admin')
      })

      const names = async () => (await b.members.list(id.space!)).map((m) => m.profile.username).sort()

      it('ends the membership and keeps the person out until the ban is lifted', async () => {
        await b.bans.add(id.space!, id.guest!, id.admin!, 'spam')
        expect(await names()).toEqual(['admin', 'owner'])
        expect(await b.bans.list(id.space!)).toMatchObject([{ user_id: id.guest, banned_by: id.admin, reason: 'spam' }])
        await expect(b.members.join(id.space!, id.guest!)).rejects.toThrow()
        await b.bans.remove(id.space!, id.guest!)
        await b.members.join(id.space!, id.guest!)
        expect(await names()).toEqual(['admin', 'guest', 'owner'])
        await expect(b.bans.remove(id.space!, id.guest!)).rejects.toThrow()
      })

      it('nobody bans the owner or themselves, only the owner bans an admin', async () => {
        for (const [target, by] of [['owner', 'admin'], ['admin', 'admin'], ['owner', 'owner']]) {
          await expect(b.bans.add(id.space!, id[target!]!, id[by!]!)).rejects.toThrow()
        }
        expect(await names()).toEqual(['admin', 'guest', 'owner'])
        await b.bans.add(id.space!, id.admin!, id.owner!)
        expect(await names()).toEqual(['guest', 'owner'])
      })
    })

    describe('mutes', () => {
      it('moderators mute and unmute members, who write nothing meanwhile', async () => {
        const b = getBackend()
        const id: Record<string, string> = {}
        for (const name of ['guest', 'owner', 'mod']) {
          await b.auth.register(`${name}@b.com`, 'pass', name)
          id[name] = (await b.profiles.getByUsername(name)).id
        }
        const space = (await b.servers.create({ name: 'Mutes' }, id.owner!)).id
        const channel = (await b.channels.list(space))[0]!.id
        for (const name of ['guest', 'mod']) await b.members.join(space, id[name]!)
        const post = await b.forum.createPost(space, 'thread', 'Before', id.owner!)
        const writes = () => [
          () => b.messages.send(channel, id.guest!, 'hi'),
          () => b.forum.createPost(space, 'thread', 'Title', id.guest!),
          () => b.forum.addComment(post.id, id.guest!, 'hi'),
          () => b.polls.create(channel, 'Why?', ['a', 'b'], id.guest!),
        ]

        await expect(b.mutes.add(space, id.guest!, id.mod!)).rejects.toThrow() // a plain member so far
        await b.members.updateRole(space, id.mod!, 'moderator')
        await expect(b.mutes.add(space, id.owner!, id.mod!)).rejects.toThrow()
        await b.mutes.add(space, id.guest!, id.mod!, 'spam')
        expect(await b.mutes.list(space)).toMatchObject([
          { user_id: id.guest, reason: 'spam', user_profile: { username: 'guest' }, muted_by_profile: { username: 'mod' } },
        ])
        for (const write of writes()) await expect(write()).rejects.toThrow('muted')

        await b.mutes.remove(space, id.guest!)
        for (const write of writes()) await expect(write()).resolves.toBeDefined()
        await expect(b.mutes.remove(space, id.guest!)).rejects.toThrow()

        await b.mutes.add(space, id.guest!, id.mod!, '', new Date(Date.now() - 1000).toISOString()) // ran out
        for (const write of writes()) await expect(write()).resolves.toBeDefined()
      })
    })

    // ── messages ──────────────────────────────────────────────────────────────

    describe('messages', () => {
      let b: Backend
      let ownerId: string
      let channelId: string

      beforeEach(async () => {
        b = getBackend()
        await b.auth.register('owner@b.com', 'pass', 'owner')
        const community = await b.community.get()
        ownerId = community.owner_id!
        const server = await b.servers.create({ name: 'Test Space' }, ownerId)
        const channels = await b.channels.list(server.id)
        channelId = channels[0].id
      })

      it('list returns empty for a channel with no messages', async () => {
        const { messages, hasMore } = await b.messages.list(channelId)
        expect(messages).toEqual([])
        expect(hasMore).toBe(false)
      })

      it('send returns the message with attached profile', async () => {
        const msg = await b.messages.send(channelId, ownerId, 'Hello!')
        expect(msg.content).toBe('Hello!')
        expect(msg.author_id).toBe(ownerId)
        expect(msg).toHaveProperty('profile')
        expect(msg.profile.id).toBe(ownerId)
      })

      it('list returns messages in chronological order', async () => {
        vi.useFakeTimers()
        vi.setSystemTime(new Date('2026-01-01T00:00:00.000Z'))
        await b.messages.send(channelId, ownerId, 'first')
        vi.advanceTimersByTime(1000)
        await b.messages.send(channelId, ownerId, 'second')
        vi.useRealTimers()
        const { messages } = await b.messages.list(channelId)
        expect(messages[0].content).toBe('first')
        expect(messages[1].content).toBe('second')
      })

      it('edit updates message content', async () => {
        const msg = await b.messages.send(channelId, ownerId, 'original')
        await b.messages.edit(msg.id, 'updated')
        const { messages } = await b.messages.list(channelId)
        expect(messages.find((m) => m.id === msg.id)?.content).toBe('updated')
      })

      it('delete removes the message', async () => {
        const msg = await b.messages.send(channelId, ownerId, 'delete me')
        await b.messages.delete(msg.id)
        await expect(b.messages.delete(msg.id)).rejects.toThrow()
        const { messages } = await b.messages.list(channelId)
        expect(messages.find((m) => m.id === msg.id)).toBeUndefined()
      })

      it('pin and unpin toggle pinned state', async () => {
        const msg = await b.messages.send(channelId, ownerId, 'pin me')
        await b.messages.pin(msg.id)
        const pinned = await b.messages.listPinned(channelId)
        expect(pinned.some((m) => m.id === msg.id)).toBe(true)
        await b.messages.unpin(msg.id)
        const unpinned = await b.messages.listPinned(channelId)
        expect(unpinned.find((m) => m.id === msg.id)).toBeUndefined()
      })
    })

    // ── boards ────────────────────────────────────────────────────────────────

    describe('boards', () => {
      let b: Backend
      let ownerId: string
      let spaceId: string
      const row = (n: number, note = 'why') => ({ id: crypto.randomUUID(), url: 'https://example.org/', title: `t${n}`, note, section: null, position: n })
      const three = () => [row(0), row(1), row(2)]

      beforeEach(async () => {
        b = getBackend()
        await b.auth.register('owner@b.com', 'pass', 'owner')
        ownerId = (await b.community.get()).owner_id!
        spaceId = (await b.servers.create({ name: 'Home' }, ownerId)).id
      })

      async function published(slug = 'my-board') {
        const board = await b.boards.create({ space_id: spaceId, title: 'Mine' })
        await b.boards.update(board.id, { intro: 'hello' })
        await b.boards.saveItems(board.id, three())
        await b.boards.publish(board.id, slug)
        return board.id
      }

      it('starts private and is listed for its owner only', async () => {
        const board = await b.boards.create({ space_id: spaceId, title: 'Mine' })
        expect(board).toMatchObject({ status: 'private', owner_id: ownerId, slug: null })
        expect((await b.boards.listOwn(ownerId)).map((x) => x.id)).toEqual([board.id])
        expect(await b.boards.listPublished()).toEqual([])
      })

      it('saveItems replaces the items and keeps their order', async () => {
        const board = await b.boards.create({ space_id: spaceId, title: 'Mine' })
        const [x, y, z] = three()
        await b.boards.saveItems(board.id, [x!, y!, z!])
        await b.boards.saveItems(board.id, [{ ...z!, position: 0 }, { ...x!, position: 1 }])
        expect((await b.boards.get(board.id))!.items.map((i) => i.title)).toEqual(['t2', 't0'])
        await b.boards.saveItems(board.id, [])
        expect((await b.boards.get(board.id))!.items).toEqual([])
      })

      it('publishes only a complete board, under an address that is kept', async () => {
        const board = await b.boards.create({ space_id: spaceId, title: 'Mine' })
        await expect(b.boards.publish(board.id, 'my-board')).rejects.toMatchObject({ code: '23514' })
        const id = await published()
        expect(await b.boards.get('my-board')).toMatchObject({ id, status: 'published', owner: { username: 'owner' } })
        expect((await b.boards.listPublished())[0]).toMatchObject({ id, item_count: 3 })
        await b.boards.unpublish(id)
        expect(await b.boards.publish(id)).toBe('my-board')
        await expect(published()).rejects.toMatchObject({ code: '23505' })
      })

      it('keeps a published board complete', async () => {
        const id = await published()
        await expect(b.boards.saveItems(id, [row(0)])).rejects.toMatchObject({ code: '23514' })
        await expect(b.boards.saveItems(id, [row(0), row(1, ' ')])).rejects.toMatchObject({ code: '23514' })
        await b.boards.saveItems(id, [row(0), row(1)])
        expect((await b.boards.get(id))!.items).toHaveLength(2)
        await expect(b.boards.update(id, { intro: ' ' })).rejects.toMatchObject({ code: '23514' })
      })

      it('hides and restores', async () => {
        const id = await published()
        await b.boards.hide(id)
        expect(await b.boards.listPublished()).toEqual([])
        expect((await b.boards.listHidden()).map((x) => x.id)).toEqual([id])
        await expect(b.boards.publish(id)).rejects.toThrow()
        await b.boards.restore(id)
        expect((await b.boards.get(id))!.status).toBe('published')
      })

      it('copies into a private board that credits the original', async () => {
        const id = await published()
        const copyId = await b.boards.copy(id)
        const copy = await b.boards.get(copyId)
        expect(copy).toMatchObject({ status: 'private', slug: null, copied_from: id, copied_from_title: 'Mine', intro: 'hello' })
        expect(copy!.items).toHaveLength(3)
        await expect(b.boards.copy(copyId)).rejects.toMatchObject({ code: 'P0002' })
      })

      it('opens one discussion per board', async () => {
        const id = await published()
        const postId = await b.boards.discuss(id, 'about it')
        expect(await b.boards.discuss(id, 'again')).toBe(postId)
        expect((await b.forum.listBySpace(spaceId)).map((p) => p.title)).toEqual(['Mine'])
      })

      it('is gone after deleting', async () => {
        const id = await published()
        await b.boards.delete(id)
        expect(await b.boards.get(id)).toBeNull()
      })
    })
  })
}

// ── Run against local backend ────────────────────────────────────────────────

describeBackendContract('local', makeBackend)

// ── Supabase backend (skip until CI has a Supabase fixture) ─────────────────
// import { createClient } from '@supabase/supabase-js'
// import { createSupabaseBackend } from '@/lib/backend/supabase-backend'
//
// function makeSupabaseBackend(): Backend {
//   const client = createClient(
//     process.env.VITE_SUPABASE_URL!,
//     process.env.VITE_SUPABASE_ANON_KEY!,
//   )
//   return createSupabaseBackend(client)
// }
//
// describe.skip('Backend contract — supabase', () => {
//   describeBackendContract('supabase', makeSupabaseBackend)
// })
