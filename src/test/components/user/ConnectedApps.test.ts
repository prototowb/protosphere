/**
 * Settings → Connected apps (PTSPH-213).
 */
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'

const { listConnectedApps, revokeConnectedApp, toastShow } = vi.hoisted(() => ({
  listConnectedApps: vi.fn(),
  revokeConnectedApp: vi.fn(),
  toastShow: vi.fn(),
}))

vi.mock('@/lib/oauthApps', () => ({ listConnectedApps, revokeConnectedApp }))
vi.mock('@/stores/toast', () => ({ useToastStore: () => ({ show: toastShow }) }))

import ConnectedApps from '@/components/user/ConnectedApps.vue'

const LEARN = { clientId: 'c1', name: 'Protocode Learn', trusted: false, scopes: ['openid', 'email'], grantedAt: '2026-12-01T10:00:00Z' }
const OTHER = { clientId: 'c2', name: 'Other App', trusted: true, scopes: ['openid'], grantedAt: '2026-12-02T10:00:00Z' }

describe('ConnectedApps', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    listConnectedApps.mockResolvedValue([LEARN, OTHER])
    revokeConnectedApp.mockResolvedValue(undefined)
  })

  async function mountIt() {
    const wrapper = mount(ConnectedApps)
    await flushPromises()
    return wrapper
  }

  it('lists the apps with what they can see', async () => {
    const wrapper = await mountIt()
    const learn = wrapper.find('[data-testid="connected-app-c1"]')
    expect(learn.text()).toContain('Protocode Learn')
    expect(learn.text()).toContain('Your email address')
    expect(wrapper.find('[data-testid="connected-app-c2"]').exists()).toBe(true)
  })

  it('says so when there are none', async () => {
    listConnectedApps.mockResolvedValue([])
    const wrapper = await mountIt()
    expect(wrapper.find('[data-testid="connected-apps-empty"]').exists()).toBe(true)
  })

  it('shows a load error', async () => {
    listConnectedApps.mockRejectedValue(new Error('offline'))
    const wrapper = await mountIt()
    expect(wrapper.text()).toContain('offline')
  })

  it('tells the member a trusted app can sign them in again, and how to stop it', async () => {
    const wrapper = await mountIt()
    await wrapper.find('[data-testid="connected-app-c2"] [data-testid="connected-app-revoke"]').trigger('click')
    expect(revokeConnectedApp).not.toHaveBeenCalled()
    expect(wrapper.find('[data-testid="connected-app-c2"] [data-testid="connected-app-revoke-copy"]').text()).toBe(
      'Other App is trusted on this Protosphere, so it can sign you in without asking. Revoking signs it out now; ask an admin to change its trust to stop it signing you in. Your account and data in Other App stay with Other App.',
    )
  })

  it('revokes a trusted app on confirm too', async () => {
    const wrapper = await mountIt()
    await wrapper.find('[data-testid="connected-app-c2"] [data-testid="connected-app-revoke"]').trigger('click')
    await wrapper.find('[data-testid="connected-app-c2"] [data-testid="connected-app-revoke-confirm"]').trigger('click')
    await flushPromises()
    expect(revokeConnectedApp).toHaveBeenCalledWith('c2')
    expect(wrapper.find('[data-testid="connected-app-c2"]').exists()).toBe(false)
  })

  it('explains what revoking does for an untrusted app before revoking', async () => {
    const wrapper = await mountIt()
    await wrapper.find('[data-testid="connected-app-c1"] [data-testid="connected-app-revoke"]').trigger('click')
    expect(revokeConnectedApp).not.toHaveBeenCalled()
    expect(wrapper.find('[data-testid="connected-app-c1"] [data-testid="connected-app-revoke-copy"]').text()).toBe(
      'Revoking stops signing in to Protocode Learn with Protosphere. Your account and data in Protocode Learn stay with Protocode Learn.',
    )
  })

  it('revokes on confirm and removes the app from the list', async () => {
    const wrapper = await mountIt()
    await wrapper.find('[data-testid="connected-app-c1"] [data-testid="connected-app-revoke"]').trigger('click')
    await wrapper.find('[data-testid="connected-app-revoke-confirm"]').trigger('click')
    await flushPromises()
    expect(revokeConnectedApp).toHaveBeenCalledWith('c1')
    expect(wrapper.find('[data-testid="connected-app-c1"]').exists()).toBe(false)
    expect(wrapper.find('[data-testid="connected-app-c2"]').exists()).toBe(true)
    expect(toastShow).toHaveBeenCalledWith(expect.stringContaining('Protocode Learn'), 'success')
  })

  it('keeps the app and reports a failed revoke', async () => {
    revokeConnectedApp.mockRejectedValue(new Error('denied'))
    const wrapper = await mountIt()
    await wrapper.find('[data-testid="connected-app-c1"] [data-testid="connected-app-revoke"]').trigger('click')
    await wrapper.find('[data-testid="connected-app-revoke-confirm"]').trigger('click')
    await flushPromises()
    expect(wrapper.find('[data-testid="connected-app-c1"]').exists()).toBe(true)
    expect(toastShow).toHaveBeenCalledWith('denied', 'error')
  })
})
