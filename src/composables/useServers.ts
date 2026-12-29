import { backend } from '@/lib/backend'
import { useAuthStore } from '@/stores/auth'
import { useServersStore } from '@/stores/servers'
import type { SpaceVisibility } from '@/lib/types'

export function useServers() {
  const authStore = useAuthStore()
  const serversStore = useServersStore()

  async function fetchServers() {
    if (!authStore.user?.id) return
    const [serverList, roleList] = await Promise.all([
      backend.servers.list(authStore.user.id),
      backend.members.getMyRoles(authStore.user.id),
    ])
    serversStore.servers = serverList
    const rolesMap: Record<string, string> = {}
    for (const r of roleList) rolesMap[r.server_id] = r.role
    serversStore.myRoles = rolesMap
  }

  async function createServer(name: string, description?: string, visibility?: SpaceVisibility) {
    if (!authStore.user?.id) return
    const server = await backend.servers.create({ name, description, visibility }, authStore.user.id)
    serversStore.servers.push(server)
    return server
  }

  async function updateServer(id: string, updates: { name?: string; description?: string; icon_url?: string | null; is_public?: boolean }) {
    const server = await backend.servers.update(id, updates)
    const idx = serversStore.servers.findIndex((s) => s.id === id)
    if (idx !== -1) serversStore.servers[idx] = server
    return server
  }

  async function deleteServer(id: string) {
    await backend.servers.delete(id)
    serversStore.servers = serversStore.servers.filter((s) => s.id !== id)
    if (serversStore.activeServerId === id) {
      serversStore.activeServerId = null
    }
  }

  async function joinServer(inviteCode: string) {
    if (!authStore.user?.id) return
    const server = await backend.servers.get(await backend.servers.joinWithCode(inviteCode))
    if (!serversStore.servers.some((s) => s.id === server.id)) {
      serversStore.servers.push(server)
    }
    return server
  }

  async function leaveServer(serverId: string) {
    if (!authStore.user?.id) return
    await backend.members.leave(serverId, authStore.user.id)
    serversStore.servers = serversStore.servers.filter((s) => s.id !== serverId)
    if (serversStore.activeServerId === serverId) {
      serversStore.activeServerId = null
    }
  }

  async function kickMember(serverId: string, userId: string) {
    if (!authStore.user?.id) return
    await backend.members.leave(serverId, userId)
    // Fire-and-forget audit log — don't block the operation
    backend.audit_log.log(serverId, authStore.user.id, 'member.kick', 'member', userId).catch(() => {})
  }

  async function banMember(serverId: string, userId: string, reason?: string) {
    if (!authStore.user?.id) return
    await backend.bans.add(serverId, userId, authStore.user.id, reason)
    backend.audit_log.log(serverId, authStore.user.id, 'member.ban', 'member', userId, { reason: reason ?? null }).catch(() => {})
  }

  async function unbanMember(serverId: string, userId: string) {
    if (!authStore.user?.id) return
    await backend.bans.remove(serverId, userId)
    backend.audit_log.log(serverId, authStore.user.id, 'member.unban', 'member', userId).catch(() => {})
  }

  async function getInviteCode(serverId: string) {
    return await backend.servers.getInviteCode(serverId)
  }

  async function regenerateInviteCode(serverId: string) {
    return await backend.servers.regenerateInviteCode(serverId)
  }

  return {
    fetchServers,
    createServer,
    updateServer,
    deleteServer,
    joinServer,
    leaveServer,
    kickMember,
    banMember,
    unbanMember,
    getInviteCode,
    regenerateInviteCode,
  }
}
