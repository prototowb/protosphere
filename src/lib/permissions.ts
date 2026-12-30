// Permission bitfield constants and helpers for Protosphere's role system.
// All values are BigInt to safely handle bits beyond JS's 32-bit integer operations.

export const Permission = {
  // ── Space management ─────────────────────────────────────
  MANAGE_SPACE:       1n << 0n,   // Edit space name, icon, settings
  MANAGE_ROLES:       1n << 1n,   // Create/edit/delete roles; assign roles to members
  MANAGE_INVITES:     1n << 2n,   // Create and revoke invite links
  VIEW_AUDIT_LOG:     1n << 3n,   // Read audit log entries

  // ── Channel management ───────────────────────────────────
  VIEW_CHANNEL:       1n << 8n,   // See and read a channel
  MANAGE_CHANNELS:    1n << 9n,   // Create, edit, delete channels
  MANAGE_CATEGORIES:  1n << 10n,  // Create, edit, delete categories

  // ── Messaging ────────────────────────────────────────────
  SEND_MESSAGES:      1n << 16n,  // Post messages in text channels
  ATTACH_FILES:       1n << 17n,  // Upload files and images
  EMBED_LINKS:        1n << 18n,  // Allow link previews
  MENTION_EVERYONE:   1n << 19n,  // Use @everyone / @here
  MANAGE_MESSAGES:    1n << 20n,  // Delete others' messages; pin/unpin
  ADD_REACTIONS:      1n << 21n,  // Add emoji reactions

  // ── Moderation ───────────────────────────────────────────
  KICK_MEMBERS:       1n << 24n,  // Remove members from the space
  BAN_MEMBERS:        1n << 25n,  // Permanently ban members
  MUTE_MEMBERS:       1n << 26n,  // Silence members (prevent messaging)
  MANAGE_BANS:        1n << 27n,  // View and revoke bans

  // ── Profile ──────────────────────────────────────────────
  CHANGE_NICKNAME:    1n << 32n,  // Change own nickname in the space
  MANAGE_NICKNAMES:   1n << 33n,  // Change others' nicknames

  // ── Boards ───────────────────────────────────────────────
  PUBLISH_BOARDS:     1n << 36n,  // Publish own boards; counts in the home space only

  // ── Super ────────────────────────────────────────────────
  ADMINISTRATOR:      1n << 40n,  // Bypasses all permission checks
} as const

export type PermissionKey = keyof typeof Permission
export type PermissionBits = bigint

// ── Role presets ──────────────────────────────────────────────────────────────

const ADMIN_PERMISSIONS: PermissionBits =
  Permission.MANAGE_SPACE |
  Permission.MANAGE_ROLES |
  Permission.MANAGE_INVITES |
  Permission.VIEW_AUDIT_LOG |
  Permission.VIEW_CHANNEL |
  Permission.MANAGE_CHANNELS |
  Permission.MANAGE_CATEGORIES |
  Permission.SEND_MESSAGES |
  Permission.ATTACH_FILES |
  Permission.EMBED_LINKS |
  Permission.MENTION_EVERYONE |
  Permission.MANAGE_MESSAGES |
  Permission.ADD_REACTIONS |
  Permission.KICK_MEMBERS |
  Permission.BAN_MEMBERS |
  Permission.MUTE_MEMBERS |
  Permission.MANAGE_BANS |
  Permission.CHANGE_NICKNAME |
  Permission.MANAGE_NICKNAMES

const MODERATOR_PERMISSIONS: PermissionBits =
  Permission.VIEW_AUDIT_LOG |
  Permission.VIEW_CHANNEL |
  Permission.SEND_MESSAGES |
  Permission.ATTACH_FILES |
  Permission.EMBED_LINKS |
  Permission.MANAGE_MESSAGES |
  Permission.ADD_REACTIONS |
  Permission.KICK_MEMBERS |
  Permission.MUTE_MEMBERS |
  Permission.CHANGE_NICKNAME

const MEMBER_PERMISSIONS: PermissionBits =
  Permission.VIEW_CHANNEL |
  Permission.SEND_MESSAGES |
  Permission.ATTACH_FILES |
  Permission.EMBED_LINKS |
  Permission.ADD_REACTIONS |
  Permission.CHANGE_NICKNAME

export const PermissionPresets = {
  ADMINISTRATOR: Permission.ADMINISTRATOR,
  ADMIN: ADMIN_PERMISSIONS,
  MODERATOR: MODERATOR_PERMISSIONS,
  MEMBER: MEMBER_PERMISSIONS,
} as const

// ── Names ────────────────────────────────────────────────────────────────────

export const PERMISSION_GROUPS: { label: string; perms: { key: PermissionKey; label: string }[] }[] = [
  {
    label: 'Space Management',
    perms: [
      { key: 'MANAGE_SPACE', label: 'Manage Space' },
      { key: 'MANAGE_ROLES', label: 'Manage Roles' },
      { key: 'MANAGE_INVITES', label: 'Manage Invites' },
      { key: 'VIEW_AUDIT_LOG', label: 'View Audit Log' },
    ],
  },
  {
    label: 'Channels',
    perms: [
      { key: 'VIEW_CHANNEL', label: 'View Channels' },
      { key: 'MANAGE_CHANNELS', label: 'Manage Channels' },
      { key: 'MANAGE_CATEGORIES', label: 'Manage Categories' },
    ],
  },
  {
    label: 'Messages',
    perms: [
      { key: 'SEND_MESSAGES', label: 'Send Messages' },
      { key: 'ATTACH_FILES', label: 'Attach Files' },
      { key: 'EMBED_LINKS', label: 'Embed Links' },
      { key: 'MENTION_EVERYONE', label: 'Mention Everyone' },
      { key: 'MANAGE_MESSAGES', label: 'Manage Messages' },
      { key: 'ADD_REACTIONS', label: 'Add Reactions' },
    ],
  },
  {
    label: 'Moderation',
    perms: [
      { key: 'KICK_MEMBERS', label: 'Kick Members' },
      { key: 'BAN_MEMBERS', label: 'Ban Members' },
      { key: 'MUTE_MEMBERS', label: 'Mute Members' },
      { key: 'MANAGE_BANS', label: 'Manage Bans' },
    ],
  },
  {
    label: 'Profile',
    perms: [
      { key: 'CHANGE_NICKNAME', label: 'Change Nickname' },
      { key: 'MANAGE_NICKNAMES', label: 'Manage Nicknames' },
    ],
  },
  {
    label: 'Boards',
    perms: [
      { key: 'PUBLISH_BOARDS', label: 'Publish Boards (home space only)' },
    ],
  },
  {
    label: 'Advanced',
    perms: [
      { key: 'ADMINISTRATOR', label: 'Administrator (bypasses all checks)' },
    ],
  },
]

// ── Core helpers ─────────────────────────────────────────────────────────────

/** Returns true if `resolved` includes `permission`. ADMINISTRATOR bypasses all checks. */
export function hasPermission(resolved: PermissionBits, permission: PermissionBits): boolean {
  if ((resolved & Permission.ADMINISTRATOR) !== 0n) return true
  return (resolved & permission) !== 0n
}

/** Merge multiple role permission bitfields into one resolved value (OR all bits). */
export function mergePermissions(roleBits: PermissionBits[]): PermissionBits {
  return roleBits.reduce((acc, bits) => acc | bits, 0n)
}

/**
 * Apply a channel-level override on top of a base permission set.
 * Deny bits are cleared first, then allow bits are set.
 * ADMINISTRATOR flag bypasses channel overrides.
 */
export function applyChannelOverride(
  base: PermissionBits,
  allow: PermissionBits,
  deny: PermissionBits,
): PermissionBits {
  if ((base & Permission.ADMINISTRATOR) !== 0n) return base
  return (base & ~deny) | allow
}

/**
 * Compute effective permissions from a user's roles and optional channel overrides.
 * @param rolesBits - permission bigints from each of the user's roles
 * @param overrides - channel-level { allow, deny } pairs matching the user's roles
 */
export function computePermissions(
  rolesBits: PermissionBits[],
  overrides: { allow: PermissionBits; deny: PermissionBits }[] = [],
): PermissionBits {
  const base = mergePermissions(rolesBits)
  if ((base & Permission.ADMINISTRATOR) !== 0n) return base
  let result = base
  for (const ov of overrides) {
    result = applyChannelOverride(result, ov.allow, ov.deny)
  }
  return result
}

/** Serialize a permission bigint to a decimal string for DB storage. */
export function serializePermissions(bits: PermissionBits): string {
  return bits.toString()
}

/** Deserialize a permission string or number from the DB back to bigint. */
export function deserializePermissions(value: string | number): PermissionBits {
  return BigInt(value)
}

/**
 * Compute a user's effective permissions from their assigned roles and their
 * base role. Moderators, admins and owners keep the permissions of the base
 * role whatever custom roles they have; a member's custom roles replace it.
 * Pure domain logic — no Vue/Pinia dependencies.
 */
export function resolveEffectivePermissions(
  userRoles: { permissions: string }[],
  legacyRole?: string,
): PermissionBits {
  const bits = userRoles.map((r) => deserializePermissions(r.permissions))
  if (legacyRole && (legacyRole !== 'member' || bits.length === 0)) bits.push(legacyRoleToPermissions(legacyRole))
  return computePermissions(bits)
}

/**
 * Map a legacy MemberRole string to a permission bitfield.
 * Used as a fallback when a user has no custom roles assigned yet.
 */
export function legacyRoleToPermissions(role: string): PermissionBits {
  switch (role) {
    case 'owner':     return Permission.ADMINISTRATOR
    case 'admin':     return ADMIN_PERMISSIONS
    case 'moderator': return MODERATOR_PERMISSIONS
    default:          return MEMBER_PERMISSIONS
  }
}

/**
 * Whether somebody may remove or ban a member or change their role: never
 * themselves or the space's owner, and people who may ban are for the owner
 * only. The database has the last word (migration 070), also about custom roles
 * that weren't passed in `targetRoles`.
 */
export function canActOnMember(
  ownerId: string | undefined,
  actorId: string | undefined,
  target: { user_id: string; role: string },
  targetRoles: { permissions: string }[] = [],
): boolean {
  if (!ownerId || target.user_id === actorId || target.user_id === ownerId) return false
  return actorId === ownerId || !hasPermission(resolveEffectivePermissions(targetRoles, target.role), Permission.BAN_MEMBERS)
}

/**
 * Whether somebody who may kick or mute can do it to this member: admins as in
 * canActOnMember, everybody else plain members only. The database (migration
 * 074) also protects members whose custom roles give them more.
 */
export function canSanctionMember(
  ownerId: string | undefined,
  actor: { user_id: string; role: string } | undefined,
  target: { user_id: string; role: string },
): boolean {
  if (!actor || !canActOnMember(ownerId, actor.user_id, target)) return false
  return target.role === 'member' || hasPermission(legacyRoleToPermissions(actor.role), Permission.BAN_MEMBERS)
}

/**
 * What somebody's custom roles allow them to hand out: what every member has
 * and what they hold; nothing without "Manage Roles". Same as the database
 * (migration 071), where the base role doesn't count.
 */
export function grantablePermissions(userRoles: { permissions: string }[], isOwner: boolean): PermissionBits {
  const held = isOwner ? Permission.ADMINISTRATOR : resolveEffectivePermissions(userRoles)
  if (!hasPermission(held, Permission.MANAGE_ROLES)) return 0n
  return held | MEMBER_PERMISSIONS
}

/** Whether somebody may give a role to a member or take it away, as far as the role is concerned. */
export function canGiveRole(grantable: PermissionBits, role: { permissions: string }): boolean {
  if (grantable === 0n) return false
  return hasPermission(grantable, Permission.ADMINISTRATOR) || (deserializePermissions(role.permissions) & ~grantable) === 0n
}

/** What a role adds to what every member has, as the names of its permissions. */
export function addedPermissionLabels(role: { permissions: string }): string[] {
  const bits = deserializePermissions(role.permissions)
  const added = (bits & Permission.ADMINISTRATOR) !== 0n ? Permission.ADMINISTRATOR : bits & ~MEMBER_PERMISSIONS
  return PERMISSION_GROUPS.flatMap((g) => g.perms).filter((p) => (added & Permission[p.key]) !== 0n).map((p) => p.label)
}

/**
 * Whether somebody may change or delete a role: only with permissions they can
 * hand out. System roles and roles that allow banning are for the owner only.
 */
export function canChangeRole(
  grantable: PermissionBits,
  isOwner: boolean,
  role: { permissions: string; is_system: boolean },
): boolean {
  if (isOwner) return true
  if (role.is_system || hasPermission(deserializePermissions(role.permissions), Permission.BAN_MEMBERS)) return false
  return canGiveRole(grantable, role)
}
