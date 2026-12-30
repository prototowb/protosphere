import { describe, it, expect, vi } from 'vitest'
import { memberContextItems, serverHeaderContextItems } from '@/lib/contextMenuItems'

type Args = Parameters<typeof memberContextItems>
const member = { user_id: 'u', role: 'member' } as Args[0]
const noop = vi.fn()
const base = { isMe: false, onViewProfile: noop, onOpenDM: noop, onCopyUsername: noop }
const labels = (opts: Partial<Args[1]>) => memberContextItems(member, { ...base, ...opts }).map((i) => i.label)

describe('memberContextItems', () => {
  it('offers Kick to somebody who cannot change roles', () => {
    const items = labels({ onKick: noop })
    expect(items).toContain('Kick')
    expect(items).not.toContain('Ban')
    expect(items).not.toContain('Make Moderator')
  })

  it('offers role changes to somebody who can change roles', () => {
    expect(labels({ onChangeRole: noop })).toContain('Make Moderator')
  })

  it('offers Unmute for somebody who is muted', () => {
    const items = labels({ onUnmute: noop })
    expect(items).toContain('Unmute')
    expect(items).not.toContain('Mute')
  })

  it('offers nothing of that for yourself', () => {
    const items = labels({ isMe: true, onChangeRole: noop, onKick: noop, onBan: noop, onMute: noop, onUnmute: noop })
    expect(items).toEqual(['View Profile', 'Copy Username'])
  })
})

describe('serverHeaderContextItems', () => {
  it('offers categories and settings without the right to manage channels', () => {
    const items = serverHeaderContextItems({
      isOwner: false, canManageChannels: false, onInvite: noop, onCreateChannel: noop, onCreateCategory: noop, onServerSettings: noop,
    }).map((i) => i.label)
    expect(items).toContain('Create Category')
    expect(items).toContain('Space Settings')
    expect(items).not.toContain('Create Channel')
  })
})
