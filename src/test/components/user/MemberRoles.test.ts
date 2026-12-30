import { describe, it, expect, vi, beforeEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import type { Member, Profile, Role } from '@/lib/types'

const { roles } = vi.hoisted(() => ({
  roles: { listUserRoles: vi.fn(), assignRole: vi.fn(), removeRole: vi.fn() },
}))

vi.mock('@/lib/backend', () => ({
  isLocalMode: true,
  backend: { roles, audit_log: { log: vi.fn().mockResolvedValue(undefined) } },
}))

import MemberRoles from '@/components/user/MemberRoles.vue'
import { Permission, PermissionPresets, serializePermissions } from '@/lib/permissions'
import { useAuthStore } from '@/stores/auth'
import { useRolesStore } from '@/stores/roles'
import { useToastStore } from '@/stores/toast'

const role = (name: string, bits: bigint, is_system = false) =>
  ({ id: name, server_id: 's', name, color: null, permissions: serializePermissions(bits), is_system }) as Role
const ALL = [
  role('Owner', Permission.ADMINISTRATOR, true),
  role('Member', PermissionPresets.MEMBER, true),
  role('Publisher', Permission.PUBLISH_BOARDS),
  role('Helper', Permission.MANAGE_ROLES),
]

/** `me` looks at `target`; both by their roles. The owner of the space is "o". */
async function open(me: string, target: { id?: string; role?: string; roles?: string[] } = {}, myRoles: string[] = []) {
  const of = (names: string[]) => ALL.filter((r) => names.includes(r.name))
  let held = target.roles ?? []
  roles.listUserRoles.mockImplementation(async () => of(held))
  roles.assignRole.mockImplementation(async (_: string, id: string) => { held = [...held, id] })
  roles.removeRole.mockImplementation(async (_: string, id: string) => { held = held.filter((h) => h !== id) })
  useAuthStore().user = { id: me } as never
  useRolesStore().setServerRoles('s', ALL)
  useRolesStore().setUserRoles('s', me, of(myRoles))
  const wrapper = mount(MemberRoles, {
    props: {
      member: { server_id: 's', user_id: target.id ?? 't', role: target.role ?? 'member', profile: { display_name: 'Tess' } } as Member & { profile: Profile },
      ownerId: 'o',
    },
  })
  await flushPromises()
  const boxes = () => Object.fromEntries(wrapper.findAll('[role=checkbox]').map((b) => [b.find('span.truncate').text(), b.attributes('aria-checked') === 'true']))
  const click = async (name: string) => {
    await wrapper.findAll('[role=checkbox]').find((b) => b.text().startsWith(name))!.trigger('click')
    await flushPromises()
  }
  return { wrapper, boxes, click }
}

describe('MemberRoles', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    setActivePinia(createPinia())
  })

  it('lets the owner give a role and take it away again', async () => {
    const { boxes, click } = await open('o')
    expect(boxes()).toEqual({ Owner: false, Publisher: false, Helper: false })
    await click('Publisher')
    expect(roles.assignRole).toHaveBeenCalledWith('t', 'Publisher')
    expect(boxes().Publisher).toBe(true)
    await click('Publisher')
    expect(roles.removeRole).toHaveBeenCalledWith('t', 'Publisher')
    expect(boxes().Publisher).toBe(false)
  })

  it('asks before giving a role that only the owner can take away', async () => {
    const { wrapper, boxes, click } = await open('o')
    await click('Owner')
    expect(roles.assignRole).not.toHaveBeenCalled()
    expect(wrapper.text()).toContain('Give the role Owner?')
    await wrapper.findAll('button').find((b) => b.text() === 'Give role')!.trigger('click')
    await flushPromises()
    expect(boxes().Owner).toBe(true)
    expect(wrapper.text()).not.toContain('Give the role Owner?')
  })

  it('offers people with "Manage Roles" only what they hold, and shows the rest', async () => {
    const { boxes, wrapper } = await open('me', { roles: ['Publisher'] }, ['Helper'])
    expect(boxes()).toEqual({ Publisher: true, Helper: false })
    expect(wrapper.findAll('[role=checkbox]').map((b) => b.attributes('disabled') !== undefined)).toEqual([true, false])
  })

  it.each([
    ['without "Manage Roles"', 'me', {}, []],
    ['for yourself', 'me', { id: 'me' }, ['Helper']],
    ['for an admin, unless you are the owner', 'me', { role: 'admin' }, ['Helper']],
  ])('only shows the roles %s', async (_, me, target, mine) => {
    const { wrapper, boxes } = await open(me, { ...target, roles: ['Publisher', 'Member'] }, [...mine, 'Publisher'])
    expect(boxes()).toEqual({})
    expect(wrapper.text()).toContain('Publisher')
    expect(wrapper.text()).not.toContain('Member')
  })

  it('shows nothing for people without extra roles and for the owner', async () => {
    expect((await open('me', { roles: ['Member'] })).wrapper.text()).toBe('')
    expect((await open('me', { id: 'o', role: 'owner', roles: ['Owner'] }, ['Helper'])).wrapper.text()).toBe('')
  })

  it('says so when a change fails, and shows what is saved', async () => {
    const { boxes, click } = await open('o')
    roles.assignRole.mockRejectedValue(new Error('refused'))
    await click('Publisher')
    expect(boxes().Publisher).toBe(false)
    expect(useToastStore().toasts.map((t) => t.variant)).toEqual(['error'])
  })
})
