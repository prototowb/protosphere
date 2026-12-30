import { computed } from 'vue'
import type { Ref, ComputedRef } from 'vue'
import { useRolesStore } from '@/stores/roles'
import { useAuthStore } from '@/stores/auth'
import {
  hasPermission,
  resolveEffectivePermissions,
  type PermissionBits,
} from '@/lib/permissions'

/**
 * Provides permission checks for the current user in a given space.
 *
 * @param serverId    - reactive ref to the current server/space ID
 * @param memberRole  - optional base role; moderators, admins and owners keep its permissions
 */
export function usePermissions(
  serverId: Ref<string | undefined>,
  memberRole?: Ref<string>,
) {
  const rolesStore = useRolesStore()
  const authStore = useAuthStore()

  const resolvedPermissions = computed((): PermissionBits => {
    const uid = authStore.user?.id
    if (!uid || !serverId.value) return 0n
    return resolveEffectivePermissions(
      rolesStore.getUserRoles(serverId.value, uid),
      memberRole?.value,
    )
  })

  /**
   * Returns a reactive computed ref that is true when the current user
   * has the given permission. Use this in templates and for reactive derivations.
   */
  function can(permission: PermissionBits): ComputedRef<boolean> {
    return computed(() => hasPermission(resolvedPermissions.value, permission))
  }

  /**
   * Synchronous, non-reactive check. Useful inside event handlers.
   */
  function check(permission: PermissionBits): boolean {
    return hasPermission(resolvedPermissions.value, permission)
  }

  /**
   * Like check(), but from custom roles only: some database rules (muting,
   * categories) don't count the base role.
   */
  function checkRoles(permission: PermissionBits): boolean {
    const uid = authStore.user?.id
    if (!uid || !serverId.value) return false
    return hasPermission(resolveEffectivePermissions(rolesStore.getUserRoles(serverId.value, uid)), permission)
  }

  return { can, check, checkRoles, resolvedPermissions }
}
