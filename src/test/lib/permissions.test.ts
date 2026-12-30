import { describe, it, expect } from 'vitest'
import {
  addedPermissionLabels,
  canActOnMember,
  canChangeRole,
  canGiveRole,
  canSanctionMember,
  grantablePermissions,
  Permission,
  PermissionPresets,
  hasPermission,
  mergePermissions,
  applyChannelOverride,
  computePermissions,
  serializePermissions,
  deserializePermissions,
  legacyRoleToPermissions,
  resolveEffectivePermissions,
} from '@/lib/permissions'

describe('hasPermission', () => {
  it('returns true when the bit is set', () => {
    expect(hasPermission(Permission.SEND_MESSAGES, Permission.SEND_MESSAGES)).toBe(true)
  })

  it('returns false when the bit is not set', () => {
    expect(hasPermission(Permission.VIEW_CHANNEL, Permission.SEND_MESSAGES)).toBe(false)
  })

  it('returns true for any permission when ADMINISTRATOR bit is set', () => {
    expect(hasPermission(Permission.ADMINISTRATOR, Permission.BAN_MEMBERS)).toBe(true)
    expect(hasPermission(Permission.ADMINISTRATOR, Permission.MANAGE_CHANNELS)).toBe(true)
  })

  it('returns false for 0n permissions', () => {
    expect(hasPermission(0n, Permission.VIEW_CHANNEL)).toBe(false)
  })

  it('handles combined bits correctly', () => {
    const bits = Permission.SEND_MESSAGES | Permission.VIEW_CHANNEL
    expect(hasPermission(bits, Permission.SEND_MESSAGES)).toBe(true)
    expect(hasPermission(bits, Permission.BAN_MEMBERS)).toBe(false)
  })
})

describe('PUBLISH_BOARDS', () => {
  it('has the bit the database checks (migration 065)', () => {
    expect(Permission.PUBLISH_BOARDS).toBe(68719476736n)
  })

  it('is given by hand: no preset but administrator includes it', () => {
    const { ADMINISTRATOR, ADMIN, MODERATOR, MEMBER } = PermissionPresets
    expect([ADMIN, MODERATOR, MEMBER].some((p) => hasPermission(p, Permission.PUBLISH_BOARDS))).toBe(false)
    expect(hasPermission(ADMINISTRATOR, Permission.PUBLISH_BOARDS)).toBe(true)
  })
})

describe('mergePermissions', () => {
  it('returns 0n for empty array', () => {
    expect(mergePermissions([])).toBe(0n)
  })

  it('ORs all bits together', () => {
    const merged = mergePermissions([Permission.SEND_MESSAGES, Permission.VIEW_CHANNEL])
    expect((merged & Permission.SEND_MESSAGES) !== 0n).toBe(true)
    expect((merged & Permission.VIEW_CHANNEL) !== 0n).toBe(true)
  })

  it('is idempotent for duplicate bits', () => {
    const a = mergePermissions([Permission.SEND_MESSAGES, Permission.SEND_MESSAGES])
    expect(a).toBe(Permission.SEND_MESSAGES)
  })
})

describe('applyChannelOverride', () => {
  it('deny bits are cleared from base', () => {
    const base = Permission.SEND_MESSAGES | Permission.VIEW_CHANNEL
    const result = applyChannelOverride(base, 0n, Permission.SEND_MESSAGES)
    expect((result & Permission.SEND_MESSAGES) !== 0n).toBe(false)
    expect((result & Permission.VIEW_CHANNEL) !== 0n).toBe(true)
  })

  it('allow bits are added to base', () => {
    const result = applyChannelOverride(0n, Permission.SEND_MESSAGES, 0n)
    expect((result & Permission.SEND_MESSAGES) !== 0n).toBe(true)
  })

  it('deny is applied before allow (allow wins over deny)', () => {
    const base = Permission.VIEW_CHANNEL
    const result = applyChannelOverride(base, Permission.SEND_MESSAGES, Permission.SEND_MESSAGES)
    expect((result & Permission.SEND_MESSAGES) !== 0n).toBe(true)
  })

  it('ADMINISTRATOR bypasses channel overrides', () => {
    const base = Permission.ADMINISTRATOR | Permission.SEND_MESSAGES
    const result = applyChannelOverride(base, 0n, Permission.SEND_MESSAGES)
    expect((result & Permission.SEND_MESSAGES) !== 0n).toBe(true)
  })
})

describe('computePermissions', () => {
  it('with no overrides returns merged roles', () => {
    const bits = computePermissions([Permission.SEND_MESSAGES, Permission.VIEW_CHANNEL])
    expect((bits & Permission.SEND_MESSAGES) !== 0n).toBe(true)
    expect((bits & Permission.VIEW_CHANNEL) !== 0n).toBe(true)
  })

  it('applies channel overrides in order', () => {
    const bits = computePermissions(
      [Permission.SEND_MESSAGES | Permission.VIEW_CHANNEL],
      [{ allow: 0n, deny: Permission.SEND_MESSAGES }],
    )
    expect((bits & Permission.SEND_MESSAGES) !== 0n).toBe(false)
  })

  it('ADMINISTRATOR skips all overrides', () => {
    const bits = computePermissions(
      [Permission.ADMINISTRATOR],
      [{ allow: 0n, deny: Permission.SEND_MESSAGES }],
    )
    expect(hasPermission(bits, Permission.SEND_MESSAGES)).toBe(true)
  })

  it('returns 0n for empty roles and no overrides', () => {
    expect(computePermissions([])).toBe(0n)
  })
})

describe('serializePermissions / deserializePermissions', () => {
  it('round-trips a simple value', () => {
    const bits = Permission.SEND_MESSAGES | Permission.VIEW_CHANNEL
    expect(deserializePermissions(serializePermissions(bits))).toBe(bits)
  })

  it('round-trips 0n', () => {
    expect(deserializePermissions(serializePermissions(0n))).toBe(0n)
  })

  it('accepts a number as input to deserialize', () => {
    expect(deserializePermissions(0)).toBe(0n)
  })

  it('serializes to a decimal string', () => {
    expect(serializePermissions(255n)).toBe('255')
  })
})

describe('legacyRoleToPermissions', () => {
  it('owner returns ADMINISTRATOR bit', () => {
    expect(legacyRoleToPermissions('owner')).toBe(Permission.ADMINISTRATOR)
  })

  it('admin returns ADMIN preset (no ADMINISTRATOR bypass bit)', () => {
    const bits = legacyRoleToPermissions('admin')
    expect((bits & Permission.ADMINISTRATOR) !== 0n).toBe(false)
    expect(hasPermission(bits, Permission.MANAGE_SPACE)).toBe(true)
  })

  it('moderator has moderation permissions', () => {
    const bits = legacyRoleToPermissions('moderator')
    expect(hasPermission(bits, Permission.KICK_MEMBERS)).toBe(true)
    expect(hasPermission(bits, Permission.MANAGE_SPACE)).toBe(false)
  })

  it('member has basic messaging permissions', () => {
    const bits = legacyRoleToPermissions('member')
    expect(hasPermission(bits, Permission.SEND_MESSAGES)).toBe(true)
    expect(hasPermission(bits, Permission.BAN_MEMBERS)).toBe(false)
  })

  it('unknown role falls back to member permissions', () => {
    const member = legacyRoleToPermissions('member')
    expect(legacyRoleToPermissions('guest')).toBe(member)
    expect(legacyRoleToPermissions('')).toBe(member)
  })
})

describe('resolveEffectivePermissions', () => {
  it('uses custom roles when present', () => {
    const memberBits = serializePermissions(Permission.SEND_MESSAGES | Permission.VIEW_CHANNEL)
    const bits = resolveEffectivePermissions([{ permissions: memberBits }])
    expect(hasPermission(bits, Permission.SEND_MESSAGES)).toBe(true)
  })

  it('falls back to legacyRole when no custom roles', () => {
    const bits = resolveEffectivePermissions([], 'owner')
    expect(hasPermission(bits, Permission.MANAGE_SPACE)).toBe(true)
  })

  it('returns 0n when no roles and no legacyRole', () => {
    expect(resolveEffectivePermissions([])).toBe(0n)
  })

  it('keeps the base role of moderators and above next to custom roles', () => {
    const member = [{ permissions: serializePermissions(PermissionPresets.MEMBER) }]
    expect(resolveEffectivePermissions(member, 'moderator')).toBe(PermissionPresets.MODERATOR)
    expect(resolveEffectivePermissions(member, 'admin')).toBe(PermissionPresets.ADMIN)
    expect(hasPermission(resolveEffectivePermissions(member, 'owner'), Permission.MANAGE_SPACE)).toBe(true)
  })

  it("replaces a member's base role with their custom roles", () => {
    const roles = [{ permissions: serializePermissions(Permission.VIEW_CHANNEL) }]
    expect(resolveEffectivePermissions(roles, 'member')).toBe(Permission.VIEW_CHANNEL)
  })
})

describe('PermissionPresets', () => {
  it('MEMBER cannot ban', () => {
    expect(hasPermission(PermissionPresets.MEMBER, Permission.BAN_MEMBERS)).toBe(false)
  })

  it('MODERATOR can kick but not ban', () => {
    expect(hasPermission(PermissionPresets.MODERATOR, Permission.KICK_MEMBERS)).toBe(true)
    expect(hasPermission(PermissionPresets.MODERATOR, Permission.BAN_MEMBERS)).toBe(false)
  })

  it('ADMIN can ban', () => {
    expect(hasPermission(PermissionPresets.ADMIN, Permission.BAN_MEMBERS)).toBe(true)
  })

  it('ADMINISTRATOR bypasses all checks', () => {
    expect(hasPermission(PermissionPresets.ADMINISTRATOR, Permission.MANAGE_SPACE)).toBe(true)
  })
})

describe('canActOnMember', () => {
  const as = (role: string, user_id = 'target') => ({ user_id, role })

  it('lets admins and moderators act on members and moderators', () => {
    expect(canActOnMember('owner', 'actor', as('member'))).toBe(true)
    expect(canActOnMember('owner', 'actor', as('moderator'))).toBe(true)
  })

  it('leaves admins to the owner', () => {
    expect(canActOnMember('owner', 'actor', as('admin'))).toBe(false)
    expect(canActOnMember('owner', 'owner', as('admin'))).toBe(true)
  })

  it('protects the owner whatever their role says, and yourself', () => {
    expect(canActOnMember('owner', 'actor', as('member', 'owner'))).toBe(false)
    expect(canActOnMember('owner', 'owner', as('owner', 'owner'))).toBe(false)
    expect(canActOnMember('owner', 'actor', as('member', 'actor'))).toBe(false)
  })

  it('leaves people whose custom roles allow banning to the owner', () => {
    const roles = [{ permissions: serializePermissions(Permission.BAN_MEMBERS) }]
    expect(canActOnMember('owner', 'actor', as('member'), roles)).toBe(false)
    expect(canActOnMember('owner', 'owner', as('member'), roles)).toBe(true)
    expect(canActOnMember('owner', 'actor', as('member'), [{ permissions: serializePermissions(Permission.PUBLISH_BOARDS) }])).toBe(true)
  })

  it('allows nothing before the space is loaded', () => {
    expect(canActOnMember(undefined, 'actor', as('member'))).toBe(false)
  })
})

describe('canSanctionMember', () => {
  const as = (role: string, user_id = role) => ({ user_id, role })
  const targets = (actor: ReturnType<typeof as>) =>
    ['member', 'moderator', 'admin', 'owner'].filter((role) => canSanctionMember('owner', actor, as(role)))

  it('moderators and members with "Kick Members" or "Mute Members": plain members', () => {
    expect(targets(as('moderator', 'actor'))).toEqual(['member'])
    expect(targets(as('member', 'actor'))).toEqual(['member'])
  })

  it('admins also moderators, the owner everybody else', () => {
    expect(targets(as('admin', 'actor'))).toEqual(['member', 'moderator'])
    expect(targets(as('owner'))).toEqual(['member', 'moderator', 'admin'])
  })

  it('nobody themselves, and nothing works before the members are loaded', () => {
    expect(canSanctionMember('owner', as('member', 'actor'), as('member', 'actor'))).toBe(false)
    expect(canSanctionMember('owner', undefined, as('member'))).toBe(false)
  })
})

describe('handing out and changing roles', () => {
  const role = (bits: bigint, is_system = false) => ({ permissions: serializePermissions(bits), is_system })
  const { MANAGE_ROLES, MANAGE_MESSAGES, KICK_MEMBERS, BAN_MEMBERS, ADMINISTRATOR, SEND_MESSAGES } = Permission

  it('needs "Manage Roles" and covers what the person holds and what every member has', () => {
    expect(grantablePermissions([role(KICK_MEMBERS)], false)).toBe(0n)
    const bits = grantablePermissions([role(MANAGE_ROLES), role(KICK_MEMBERS)], false)
    expect([MANAGE_ROLES, KICK_MEMBERS, SEND_MESSAGES].every((p) => hasPermission(bits, p))).toBe(true)
    expect([MANAGE_MESSAGES, BAN_MEMBERS, ADMINISTRATOR].some((p) => hasPermission(bits, p))).toBe(false)
    expect(hasPermission(grantablePermissions([], true), ADMINISTRATOR)).toBe(true)
  })

  it('a role can be changed only if everything in it can be handed out', () => {
    const bits = grantablePermissions([role(MANAGE_ROLES | KICK_MEMBERS)], false)
    expect(canChangeRole(bits, false, role(KICK_MEMBERS | SEND_MESSAGES))).toBe(true)
    expect(canChangeRole(bits, false, role(KICK_MEMBERS | MANAGE_MESSAGES))).toBe(false)
    expect(canChangeRole(0n, false, role(0n))).toBe(false)
  })

  it('a role can be given if everything in it can be handed out, also a system role', () => {
    const bits = grantablePermissions([role(MANAGE_ROLES | KICK_MEMBERS)], false)
    expect(canGiveRole(bits, role(KICK_MEMBERS | SEND_MESSAGES, true))).toBe(true)
    expect(canGiveRole(bits, role(KICK_MEMBERS | MANAGE_MESSAGES))).toBe(false)
    expect(canGiveRole(bits, role(ADMINISTRATOR))).toBe(false)
    expect(canGiveRole(0n, role(0n))).toBe(false)
    expect(canGiveRole(grantablePermissions([], true), role(ADMINISTRATOR))).toBe(true)
  })

  it('names what a role adds to what every member has', () => {
    expect(addedPermissionLabels(role(PermissionPresets.MEMBER))).toEqual([])
    expect(addedPermissionLabels(role(SEND_MESSAGES | KICK_MEMBERS | MANAGE_ROLES))).toEqual(['Manage Roles', 'Kick Members'])
    expect(addedPermissionLabels(role(ADMINISTRATOR | KICK_MEMBERS))).toEqual(['Administrator (bypasses all checks)'])
  })

  it('system roles and roles that allow banning are for the owner, also for administrators', () => {
    const bits = grantablePermissions([role(ADMINISTRATOR)], false)
    expect(canChangeRole(bits, false, role(MANAGE_MESSAGES))).toBe(true)
    for (const r of [role(0n, true), role(BAN_MEMBERS), role(ADMINISTRATOR)]) {
      expect(canChangeRole(bits, false, r)).toBe(false)
      expect(canChangeRole(bits, true, r)).toBe(true)
    }
  })
})
