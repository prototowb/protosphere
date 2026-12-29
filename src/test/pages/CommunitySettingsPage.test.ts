import { describe, it, expect, vi, beforeEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import type { CommunitySettings } from '@/lib/types'

const { mockUpdateCommunity, mockFetchCommunity, mockToastShow } = vi.hoisted(() => ({
  mockUpdateCommunity: vi.fn(),
  mockFetchCommunity: vi.fn(),
  mockToastShow: vi.fn(),
}))

vi.mock('@/composables/useCommunity', () => ({
  useCommunity: () => ({
    fetchCommunity: mockFetchCommunity,
    updateCommunity: mockUpdateCommunity,
  }),
}))

vi.mock('@/composables/useServers', () => ({
  useServers: () => ({ fetchServers: vi.fn().mockResolvedValue(undefined) }),
}))

vi.mock('@/stores/toast', () => ({
  useToastStore: () => ({ show: mockToastShow }),
}))

vi.mock('vue-router', () => ({
  useRouter: () => ({ back: vi.fn() }),
}))

import CommunitySettingsPage from '@/pages/CommunitySettingsPage.vue'
import { useCommunityStore } from '@/stores/community'
import { useAuthStore } from '@/stores/auth'
import { useServersStore } from '@/stores/servers'

const fakeSettings = (overrides: Partial<CommunitySettings> = {}): CommunitySettings => ({
  id: 'cs-1',
  name: 'Test Community',
  description: 'A test community',
  logo_url: 'https://example.com/logo.png',
  banner_url: 'https://example.com/banner.png',
  registration_mode: 'open',
  rules: 'Be nice',
  welcome_message: 'Welcome!',
  setup_complete: true,
  owner_id: 'u1',
  home_space_id: null,
  created_at: '2024-01-01T00:00:00Z',
  updated_at: '2024-01-01T00:00:00Z',
  ...overrides,
})

describe('CommunitySettingsPage — Branding section', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    mockFetchCommunity.mockResolvedValue(undefined)
    mockUpdateCommunity.mockResolvedValue(undefined)
  })

  function mountPage(settings?: CommunitySettings, userId = 'u1') {
    const pinia = createPinia()
    setActivePinia(pinia)
    useAuthStore().user = { id: userId, email: 'a@b.com' } as never
    useServersStore().servers = [{ id: 's1', name: 'Main' }] as never
    const wrapper = mount(CommunitySettingsPage, { global: { plugins: [pinia] } })
    if (settings) {
      const store = useCommunityStore()
      store.settings = settings
    }
    return wrapper
  }

  it('the community owner chooses the home space', async () => {
    const wrapper = mountPage(fakeSettings())
    await flushPromises()
    await wrapper.find('#home-space').setValue('s1')
    await wrapper.findAll('button').find((b) => b.text() === 'Save Changes')!.trigger('click')
    expect(mockUpdateCommunity).toHaveBeenCalledWith(expect.objectContaining({ home_space_id: 's1' }))
  })

  it('waits for the current settings before anything can be edited', async () => {
    let finish!: () => void
    mockFetchCommunity.mockReturnValue(new Promise<void>((resolve) => { finish = resolve }))
    const wrapper = mountPage(fakeSettings())
    await flushPromises()
    expect(wrapper.find('fieldset').attributes('disabled')).toBeDefined()
    finish()
    await flushPromises()
    expect(wrapper.find('fieldset').attributes('disabled')).toBeUndefined()
  })

  it('nobody else can save', async () => {
    const wrapper = mountPage(fakeSettings(), 'u2')
    await flushPromises()
    expect(wrapper.text()).toContain('Only the community owner can change these settings.')
    expect(wrapper.findAll('button').find((b) => b.text() === 'Save Changes')!.attributes('disabled')).toBeDefined()
  })

  it('logo_url input appears in the Branding section', async () => {
    const wrapper = mountPage()
    await flushPromises()
    const logoInput = wrapper.find('input[placeholder="https://example.com/logo.png"]')
    expect(logoInput.exists()).toBe(true)
  })

  it('banner_url input appears in the Branding section', async () => {
    const wrapper = mountPage()
    await flushPromises()
    const bannerInput = wrapper.find('input[placeholder="https://example.com/banner.png"]')
    expect(bannerInput.exists()).toBe(true)
  })

  it('logo and banner inputs are initialized from communityStore.settings', async () => {
    const wrapper = mountPage(fakeSettings())
    await flushPromises()

    const logoInput = wrapper.find('input[placeholder="https://example.com/logo.png"]')
    const bannerInput = wrapper.find('input[placeholder="https://example.com/banner.png"]')

    expect((logoInput.element as HTMLInputElement).value).toBe('https://example.com/logo.png')
    expect((bannerInput.element as HTMLInputElement).value).toBe('https://example.com/banner.png')
  })

  it('handleSave passes logo_url and banner_url to updateCommunity', async () => {
    const wrapper = mountPage(fakeSettings())
    await flushPromises()

    const saveBtn = wrapper.find('button[disabled], button:not([disabled])')
    // Click the Save Changes button
    const buttons = wrapper.findAll('button')
    const saveButton = buttons.find(b => b.text().includes('Save'))
    expect(saveButton).toBeTruthy()
    await saveButton!.trigger('click')
    await flushPromises()

    expect(mockUpdateCommunity).toHaveBeenCalledWith(
      expect.objectContaining({
        logo_url: 'https://example.com/logo.png',
        banner_url: 'https://example.com/banner.png',
      }),
    )
  })

  it('handleSave passes null for empty logo_url and banner_url', async () => {
    const wrapper = mountPage(fakeSettings({ logo_url: null, banner_url: null }))
    await flushPromises()

    const buttons = wrapper.findAll('button')
    const saveButton = buttons.find(b => b.text().includes('Save'))
    await saveButton!.trigger('click')
    await flushPromises()

    expect(mockUpdateCommunity).toHaveBeenCalledWith(
      expect.objectContaining({
        logo_url: null,
        banner_url: null,
      }),
    )
  })
})
