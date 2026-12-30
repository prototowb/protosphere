<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import ConfirmDialog from '@/components/ui/ConfirmDialog.vue'
import { useRoles } from '@/composables/useRoles'
import { useAuthStore } from '@/stores/auth'
import { useRolesStore } from '@/stores/roles'
import { useToastStore } from '@/stores/toast'
import {
  addedPermissionLabels, canActOnMember, canGiveRole, deserializePermissions, grantablePermissions, hasPermission, Permission,
} from '@/lib/permissions'
import type { Member, Profile, Role } from '@/lib/types'

/**
 * The extra roles of a member: everybody sees them, people who may hand them
 * out also change them. Same rules as the database (migrations 071 and 072).
 */
const props = defineProps<{
  member: Member & { profile: Profile }
  ownerId: string | undefined
}>()

const authStore = useAuthStore()
const rolesStore = useRolesStore()
const toastStore = useToastStore()
const { fetchUserRoles, assignRole, removeRole } = useRoles()

const loaded = ref(false)
const saving = ref(false)
const roleToConfirm = ref<Role | null>(null)

const myId = computed(() => authStore.user?.id ?? '')
const held = computed(() => rolesStore.getUserRoles(props.member.server_id, props.member.user_id))
const grantable = computed(() =>
  grantablePermissions(rolesStore.getUserRoles(props.member.server_id, myId.value), props.ownerId === myId.value),
)
const canEdit = computed(
  () => grantable.value !== 0n && canActOnMember(props.ownerId, myId.value, props.member, held.value),
)

// The built-in "Member" role says what everybody has anyway.
const roles = computed(() =>
  rolesStore.getServerRoles(props.member.server_id)
    .filter((role) => !role.is_system || addedPermissionLabels(role).length > 0)
    .filter((role) => holds(role) || (canEdit.value && canGiveRole(grantable.value, role))),
)

function holds(role: Role) {
  return held.value.some((r) => r.id === role.id)
}

async function load() {
  loaded.value = false
  try {
    await fetchUserRoles(props.member.server_id, props.member.user_id)
    loaded.value = true
  } catch {
    toastStore.show('The roles could not be loaded', 'error')
  }
}

watch(() => [props.member.server_id, props.member.user_id], load, { immediate: true })

function toggle(role: Role) {
  if (!holds(role) && hasPermission(deserializePermissions(role.permissions), Permission.BAN_MEMBERS)) roleToConfirm.value = role
  else change(role)
}

async function change(role: Role) {
  const { user_id, server_id, profile } = props.member
  const take = holds(role)
  roleToConfirm.value = null
  saving.value = true
  try {
    await (take ? removeRole : assignRole)(user_id, role.id, server_id)
    toastStore.show(take ? `${profile.display_name} no longer has the role ${role.name}` : `${profile.display_name} has the role ${role.name} now`, 'success')
  } catch {
    toastStore.show(`Could not change the roles of ${profile.display_name}`, 'error')
    await load()
  } finally {
    saving.value = false
  }
}
</script>

<template>
  <!-- The owner of a space may do everything, whatever their roles say. -->
  <div v-if="loaded && roles.length > 0 && member.user_id !== ownerId" class="mt-4 border-t border-bg-tertiary pt-4">
    <p class="mb-1 text-xs font-semibold uppercase text-text-muted">Extra roles</p>

    <template v-if="canEdit">
      <p class="mb-2 text-xs text-text-muted">
        They add permissions. Deleting messages and changing channels still depends on the role above.
      </p>
      <button
        v-for="role in roles"
        :key="role.id"
        type="button"
        role="checkbox"
        :aria-checked="holds(role)"
        :disabled="saving || !canGiveRole(grantable, role)"
        class="flex w-full items-start gap-2 rounded px-2 py-1.5 text-left hover:bg-bg-hover disabled:opacity-50"
        @click="toggle(role)"
      >
        <span
          class="mt-0.5 flex h-4 w-4 flex-shrink-0 items-center justify-center rounded border"
          :class="holds(role) ? 'border-accent bg-accent text-white' : 'border-text-muted'"
        >
          <svg v-if="holds(role)" class="h-3 w-3" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3">
            <polyline points="20 6 9 17 4 12" />
          </svg>
        </span>
        <span class="min-w-0">
          <span class="block truncate text-sm" :style="role.color ? { color: role.color } : undefined">{{ role.name }}</span>
          <span class="block text-xs text-text-muted">{{ addedPermissionLabels(role).join(', ') || 'No extra permissions' }}</span>
        </span>
      </button>
    </template>

    <div v-else class="flex flex-wrap gap-1">
      <span
        v-for="role in roles"
        :key="role.id"
        class="rounded bg-bg-tertiary px-2 py-0.5 text-xs font-medium"
        :style="role.color ? { color: role.color } : undefined"
      >{{ role.name }}</span>
    </div>

    <ConfirmDialog
      v-if="roleToConfirm"
      :title="`Give the role ${roleToConfirm.name}?`"
      :message="`${member.profile.display_name} gets: ${addedPermissionLabels(roleToConfirm).join(', ')}. Only the owner of the space can take this role away again.`"
      confirm-label="Give role"
      danger
      @confirm="change(roleToConfirm)"
      @cancel="roleToConfirm = null"
    />
  </div>
</template>
