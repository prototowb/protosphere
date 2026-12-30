import { describe, it, expect, vi } from 'vitest'
import { memberContextItems } from '@/lib/contextMenuItems'

type Args = Parameters<typeof memberContextItems>
const member = { user_id: 'u', role: 'member' } as Args[0]
const noop = vi.fn()
const base = { isMe: false, canManageRoles: false, onViewProfile: noop, onOpenDM: noop, onCopyUsername: noop }
const labels = (opts: Partial<Args[1]>) => memberContextItems(member, { ...base, ...opts }).map((i) => i.label)

describe('memberContextItems', () => {
  it('offers Kick to somebody who cannot manage roles', () => {
    const items = labels({ onKick: noop })
    expect(items).toContain('Kick')
    expect(items).not.toContain('Ban')
    expect(items).not.toContain('Make Moderator')
  })

  it('offers role changes only with canManageRoles', () => {
    expect(labels({ onChangeRole: noop })).not.toContain('Make Moderator')
    expect(labels({ onChangeRole: noop, canManageRoles: true })).toContain('Make Moderator')
  })

  it('offers nothing of that for yourself', () => {
    const items = labels({ isMe: true, canManageRoles: true, onChangeRole: noop, onKick: noop, onBan: noop, onMute: noop })
    expect(items).toEqual(['View Profile', 'Copy Username'])
  })
})
