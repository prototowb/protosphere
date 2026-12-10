/**
 * Admin → Integrations: "Sign in with Protosphere" settings (PTSPH-213).
 */
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import type { Integration } from '@/lib/types'

const { createIntegration, updateIntegration, toastShow, integrations } = vi.hoisted(() => ({
  createIntegration: vi.fn(),
  updateIntegration: vi.fn(),
  toastShow: vi.fn(),
  integrations: { value: [] as Integration[] },
}))

vi.mock('@/lib/supabase', () => ({ supabase: null }))
vi.mock('@/stores/toast', () => ({ useToastStore: () => ({ show: toastShow }) }))
vi.mock('@/stores/auth', () => ({ useAuthStore: () => ({ user: { id: 'owner-1' } }) }))
vi.mock('@/composables/useIntegrations', async () => {
  const { ref } = await import('vue')
  const list = ref<Integration[]>([])
  return {
    useIntegrations: () => {
      list.value = integrations.value
      return {
        integrations: list,
        loading: ref(false),
        fetchIntegrations: vi.fn(),
        createIntegration,
        updateIntegration,
        deleteIntegration: vi.fn(),
        listFieldSchemas: vi.fn().mockResolvedValue([]),
        createFieldSchema: vi.fn(),
        deleteFieldSchema: vi.fn(),
      }
    },
  }
})
vi.mock('@/components/integrations/IntegrationCard.vue', () => ({
  default: {
    props: ['integration'],
    emits: ['click'],
    template: '<button class="card" @click="$emit(\'click\')">{{ integration.name }}</button>',
  },
}))

import AdminIntegrationsPage from '@/pages/AdminIntegrationsPage.vue'

const learn = (over: Partial<Integration> = {}): Integration => ({
  id: 'i1',
  name: 'Protocode Learn',
  slug: 'protocode-learn',
  description: '',
  icon_url: null,
  api_base_url: 'https://learn.example.test',
  api_key: '',
  app_url: null,
  signing_key: null,
  oauth_client_id: null,
  oauth_trusted: false,
  auth_mode: 'same_domain_cookie',
  data_endpoint: '/functions/v1/data',
  default_ttl_seconds: 300,
  enabled: true,
  created_by: 'owner-1',
  created_at: '2026-01-01T00:00:00Z',
  updated_at: '2026-01-01T00:00:00Z',
  ...over,
})

describe('AdminIntegrationsPage: sign in with Protosphere', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    setActivePinia(createPinia())
    integrations.value = [learn()]
    updateIntegration.mockImplementation(async (_id: string, updates: Partial<Integration>) => learn(updates))
  })

  async function openDetail() {
    const wrapper = mount(AdminIntegrationsPage)
    await flushPromises()
    await wrapper.find('button.card').trigger('click')
    await flushPromises()
    return wrapper
  }

  it('shows the client id field, the trusted switch and where to register the app', async () => {
    const wrapper = await openDetail()
    const section = wrapper.find('[data-testid="integration-oauth-settings"]')
    expect(section.find('#edit-oauth-client-id').exists()).toBe(true)
    expect(section.text()).toContain('Trusted: sign in without a prompt')
    expect(section.text()).toContain('Authentication → OAuth Apps')
  })

  it('explains that changing trust only affects members who have not allowed the app yet', async () => {
    const wrapper = await openDetail()
    const help = wrapper.find('[data-testid="edit-oauth-trust-help"]').text()
    expect(help).toContain('anyone who already allowed it keeps signing in')
    expect(help).toContain('delete its OAuth client in the Supabase dashboard (Authentication → OAuth Apps)')
  })

  it('shows the same note on the create form', async () => {
    const wrapper = mount(AdminIntegrationsPage)
    await flushPromises()
    await wrapper.findAll('button').find((b) => b.text() === 'Add Integration')!.trigger('click')
    const help = wrapper.find('[data-testid="create-oauth-trust-help"]').text()
    expect(help).toContain('anyone who already allowed it keeps signing in')
    expect(help).toContain('delete its OAuth client in the Supabase dashboard (Authentication → OAuth Apps)')
  })

  it('saves a trimmed client id and the trusted flag', async () => {
    const wrapper = await openDetail()
    await wrapper.find('#edit-oauth-client-id').setValue('  client-123  ')
    await wrapper.find('#edit-oauth-trusted').setValue(true)
    await wrapper.find('[data-testid="integration-oauth-settings"]').element.closest('form')!.dispatchEvent(new Event('submit'))
    await flushPromises()
    expect(updateIntegration).toHaveBeenCalledWith('i1', expect.objectContaining({ oauth_client_id: 'client-123', oauth_trusted: true }))
  })

  it('stores a blank client id as none', async () => {
    integrations.value = [learn({ oauth_client_id: 'client-123', oauth_trusted: true })]
    const wrapper = await openDetail()
    expect((wrapper.find('#edit-oauth-client-id').element as HTMLInputElement).value).toBe('client-123')
    await wrapper.find('#edit-oauth-client-id').setValue('   ')
    await wrapper.find('[data-testid="integration-oauth-settings"]').element.closest('form')!.dispatchEvent(new Event('submit'))
    await flushPromises()
    expect(updateIntegration).toHaveBeenCalledWith('i1', expect.objectContaining({ oauth_client_id: null }))
  })

  it('creates an integration with sign-in settings', async () => {
    createIntegration.mockResolvedValue(learn())
    const wrapper = mount(AdminIntegrationsPage)
    await flushPromises()
    await wrapper.findAll('button').find((b) => b.text() === 'Add Integration')!.trigger('click')
    const inputs = wrapper.findAll('form input')
    await inputs[0]!.setValue('Other App')
    await wrapper.find('input[placeholder="https://typescript.protocode.xyz"]').setValue('https://other.example.test')
    await wrapper.find('input[placeholder="/functions/v1/protosphere-user-data"]').setValue('/data')
    await wrapper.find('#create-oauth-client-id').setValue(' client-9 ')
    await wrapper.find('form').trigger('submit')
    await flushPromises()
    expect(createIntegration).toHaveBeenCalledWith(expect.objectContaining({
      name: 'Other App',
      oauth_client_id: 'client-9',
      oauth_trusted: false,
      created_by: 'owner-1',
    }))
  })
})
