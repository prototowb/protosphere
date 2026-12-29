import { computed } from 'vue'
import { useAuthStore } from '@/stores/auth'
import { useCommunityStore } from '@/stores/community'
import { useRolesStore } from '@/stores/roles'
import { useServersStore } from '@/stores/servers'
import { useCommunity } from '@/composables/useCommunity'
import { useRoles } from '@/composables/useRoles'
import { useServers } from '@/composables/useServers'
import { hasPermission, Permission, resolveEffectivePermissions, type PermissionBits } from '@/lib/permissions'

/**
 * What the signed-in user may do with boards. Mirrors the database rules
 * (migration 065): membership plus a custom role in the board's space; the
 * legacy member role doesn't count. Publishing counts in the home space only.
 */
export function useBoardAccess() {
  const authStore = useAuthStore()
  const communityStore = useCommunityStore()
  const rolesStore = useRolesStore()
  const serversStore = useServersStore()
  const { fetchCommunity } = useCommunity()
  const { fetchServers } = useServers()
  const { fetchUserRoles } = useRoles()

  const homeSpaceId = computed(() => communityStore.settings?.home_space_id ?? null)
  const isCommunityOwner = computed(
    () => !!authStore.user && communityStore.settings?.owner_id === authStore.user.id,
  )

  function isMember(spaceId: string | null): boolean {
    return !!spaceId && serversStore.servers.some((s) => s.id === spaceId)
  }

  function can(spaceId: string | null, permission: PermissionBits): boolean {
    const uid = authStore.user?.id
    if (!uid || !spaceId || !isMember(spaceId)) return false
    return hasPermission(resolveEffectivePermissions(rolesStore.getUserRoles(spaceId, uid)), permission)
  }

  /** New boards belong to the home space, so that they can be published later. */
  const canCreate = computed(() => isMember(homeSpaceId.value))
  const canPublish = (spaceId: string | null) => spaceId === homeSpaceId.value && can(spaceId, Permission.PUBLISH_BOARDS)
  const canModerate = (spaceId: string | null) => can(spaceId, Permission.MANAGE_MESSAGES)

  /** Load what the checks need: always the home space, and `spaceId` if it is another one. */
  async function loadAccess(spaceId?: string): Promise<void> {
    const uid = authStore.user?.id
    if (!uid) return
    await Promise.all([
      communityStore.settings ? null : fetchCommunity(),
      serversStore.servers.length > 0 ? null : fetchServers(),
    ])
    const spaceIds = new Set([homeSpaceId.value, spaceId ?? null].filter((id): id is string => isMember(id)))
    await Promise.all([...spaceIds].map((id) => fetchUserRoles(id, uid)))
  }

  return { homeSpaceId, isCommunityOwner, isMember, canCreate, canPublish, canModerate, loadAccess }
}
