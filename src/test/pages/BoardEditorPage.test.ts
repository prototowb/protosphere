import { describe, it, expect, vi, beforeEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import { createMemoryHistory, createRouter, RouterView } from 'vue-router'
import { Permission, serializePermissions } from '@/lib/permissions'

const { boards, toast } = vi.hoisted(() => ({
  boards: { get: vi.fn(), create: vi.fn(), update: vi.fn(), saveItems: vi.fn(), publish: vi.fn(), unpublish: vi.fn(), delete: vi.fn() },
  toast: vi.fn(),
}))
vi.mock('@/lib/backend', () => ({ backend: { boards, roles: { listUserRoles: vi.fn(async () => roles) } }, isLocalMode: false }))
vi.mock('@/stores/toast', () => ({ useToastStore: () => ({ show: toast }) }))
vi.mock('@/components/layout/PageShell.vue', () => ({ default: { template: '<div><slot /></div>' } }))

import BoardEditorPage from '@/pages/BoardEditorPage.vue'
import { useAuthStore } from '@/stores/auth'
import { useCommunityStore } from '@/stores/community'
import { useServersStore } from '@/stores/servers'

let roles: { permissions: string }[] = []
const item = (n: number) => ({ id: `i${n}`, url: 'https://example.org/', title: `t${n}`, note: 'why', section: null, position: n })
const board = (over = {}) => ({
  id: 'b1', space_id: 'home', owner_id: 'u1', title: 'Mine', intro: 'hello', status: 'private', slug: null, items: [item(0), item(1), item(2)], ...over,
})

async function open(path: string) {
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: '/boards', component: { template: '<p>list</p>' } },
      { path: '/boards/new', name: 'board-new', component: BoardEditorPage },
      { path: '/boards/:board', name: 'board', component: { template: '<p>board</p>' } },
      { path: '/boards/:board/edit', name: 'board-edit', component: BoardEditorPage },
    ],
  })
  const pinia = createPinia()
  setActivePinia(pinia)
  const auth = useAuthStore()
  auth.user = { id: 'u1', email: 'a@b.com' } as never
  auth.session = { access_token: 'x' } as never
  useServersStore().servers = [{ id: 'home', name: 'Home' }] as never
  useCommunityStore().settings = { home_space_id: 'home', owner_id: 'other' } as never
  await router.push(path)
  const wrapper = mount(RouterView, { global: { plugins: [pinia, router] } })
  await flushPromises()
  const button = (text: string) => wrapper.findAll('button').find((b) => b.text() === text)
  return { wrapper, router, button }
}

describe('BoardEditorPage', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    roles = [{ permissions: serializePermissions(Permission.PUBLISH_BOARDS) }]
    boards.get.mockResolvedValue(board())
    boards.create.mockResolvedValue(board({ items: undefined, intro: '' }))
    boards.update.mockImplementation(async (_id, texts) => ({ ...board(), items: undefined, ...texts }))
    boards.saveItems.mockResolvedValue(undefined)
  })

  it('creates a new board with the first save and stays on it', async () => {
    const { wrapper, router } = await open('/boards/new')
    await wrapper.find('#board-title').setValue('Rust')
    await wrapper.find('input[type=url]').setValue('example.org')
    await wrapper.find('input[id$="-title"]:not(#board-title)').setValue('A')
    await wrapper.find('form').trigger('submit')
    await flushPromises()
    expect(boards.create).toHaveBeenCalledWith({ space_id: 'home', title: 'Rust' })
    expect(boards.saveItems).toHaveBeenCalledWith('b1', [expect.objectContaining({ url: 'https://example.org/', title: 'A', position: 0 })])
    expect(router.currentRoute.value.path).toBe('/boards/b1/edit')
    expect(boards.get).not.toHaveBeenCalled()
  })

  it('does not create a second board when a later step fails', async () => {
    boards.saveItems.mockRejectedValueOnce(new Error('offline'))
    const { wrapper, router } = await open('/boards/new')
    await wrapper.find('#board-title').setValue('Rust')
    await wrapper.find('form').trigger('submit')
    await flushPromises()
    expect(toast).toHaveBeenCalledWith('The board could not be saved', 'error')
    expect(router.currentRoute.value.path).toBe('/boards/b1/edit')
    expect((wrapper.find('#board-title').element as HTMLInputElement).value).toBe('Rust')
    await wrapper.find('form').trigger('submit')
    await flushPromises()
    expect(boards.create).toHaveBeenCalledTimes(1)
    expect(boards.saveItems).toHaveBeenCalledTimes(2)
  })

  it('keeps what is typed while a save is running', async () => {
    let finish!: () => void
    boards.saveItems.mockReturnValueOnce(new Promise<void>((resolve) => { finish = resolve }))
    const { wrapper } = await open('/boards/b1/edit')
    await wrapper.find('#board-intro').setValue('first')
    await wrapper.find('form').trigger('submit')
    await wrapper.find('#board-intro').setValue('first and second')
    finish()
    await flushPromises()
    expect(boards.update).toHaveBeenCalledWith('b1', { title: 'Mine', intro: 'first' })
    expect((wrapper.find('#board-intro').element as HTMLTextAreaElement).value).toBe('first and second')
    expect(wrapper.text()).toContain('Unsaved changes')
  })

  it('keeps what is wrong on screen instead of saving it', async () => {
    const { wrapper } = await open('/boards/b1/edit')
    await wrapper.find('input[type=url]').setValue('http://example.org')
    await wrapper.find('form').trigger('submit')
    await flushPromises()
    expect(wrapper.text()).toContain('Use a complete address that starts with https://')
    expect(boards.saveItems).not.toHaveBeenCalled()
  })

  it('saves, then publishes under the suggested address', async () => {
    boards.publish.mockResolvedValue('mine')
    const { button, router } = await open('/boards/b1/edit')
    await button('Save and publish')!.trigger('click')
    await flushPromises()
    expect(boards.saveItems.mock.invocationCallOrder[0]!).toBeLessThan(boards.publish.mock.invocationCallOrder[0]!)
    expect(boards.publish).toHaveBeenCalledWith('b1', 'mine')
    expect(router.currentRoute.value.path).toBe('/boards/mine')
  })

  it('offers no publishing without the permission', async () => {
    roles = []
    const { wrapper, button } = await open('/boards/b1/edit')
    expect(button('Save and publish')).toBeUndefined()
    expect(wrapper.text()).toContain('Publishing needs the "Publish Boards" permission')
  })

  it('does not save a published board that would become incomplete', async () => {
    boards.get.mockResolvedValue(board({ status: 'published', slug: 'mine', items: [item(0), item(1)] }))
    const { wrapper } = await open('/boards/b1/edit')
    await wrapper.find('button[aria-label="Remove source 1"]').trigger('click')
    await wrapper.find('form').trigger('submit')
    await flushPromises()
    expect(toast).toHaveBeenCalledWith('This board is public, so it needs: at least 2 sources', 'warning')
    expect(boards.saveItems).not.toHaveBeenCalled()
  })

  it('locks a published board after the permission is gone', async () => {
    roles = []
    boards.get.mockResolvedValue(board({ status: 'published', slug: 'mine' }))
    const { wrapper, button } = await open('/boards/b1/edit')
    expect(wrapper.find('fieldset').attributes('disabled')).toBeDefined()
    await button('Make private again')!.trigger('click')
    await flushPromises()
    expect(boards.unpublish).toHaveBeenCalledWith('b1')
    expect(wrapper.find('fieldset').attributes('disabled')).toBeUndefined()
  })

  it('asks before leaving with unsaved changes', async () => {
    const { wrapper, router, button } = await open('/boards/b1/edit')
    await wrapper.find('#board-intro').setValue('changed')
    const first = router.push('/boards')
    await flushPromises()
    await button('Cancel')!.trigger('click')
    await first
    expect(router.currentRoute.value.path).toBe('/boards/b1/edit')
    const second = router.push('/boards')
    await flushPromises()
    await button('Leave')!.trigger('click')
    await second
    expect(router.currentRoute.value.path).toBe('/boards')
  })

  it('goes back to the own boards after deleting', async () => {
    const { wrapper, router, button } = await open('/boards/b1/edit')
    await button('Delete board')!.trigger('click')
    await wrapper.findAll('button').filter((b) => b.text() === 'Delete board')[1]!.trigger('click')
    await flushPromises()
    expect(boards.delete).toHaveBeenCalledWith('b1')
    expect(router.currentRoute.value.fullPath).toBe('/boards?tab=mine')
  })

  it("does not open somebody else's board", async () => {
    boards.get.mockResolvedValue(board({ owner_id: 'u2' }))
    const { wrapper } = await open('/boards/b1/edit')
    expect(wrapper.find('form').exists()).toBe(false)
    expect(wrapper.text()).toContain("You can't edit this board")
  })
})
