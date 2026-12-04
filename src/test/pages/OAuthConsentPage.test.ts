/**
 * Sign in to apps with Protosphere: the consent page (PTSPH-213).
 */
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createRouter, createMemoryHistory } from 'vue-router'

const { getSession, getAuthorizationDetails, approveAuthorization, denyAuthorization, fetchClientTrust } = vi.hoisted(() => ({
  getSession: vi.fn(),
  getAuthorizationDetails: vi.fn(),
  approveAuthorization: vi.fn(),
  denyAuthorization: vi.fn(),
  fetchClientTrust: vi.fn(),
}))

vi.mock('@/lib/supabase', () => ({
  supabase: { auth: { getSession, oauth: { getAuthorizationDetails, approveAuthorization, denyAuthorization } } },
}))
vi.mock('@/lib/oauthApps', () => ({ fetchClientTrust }))

import OAuthConsentPage from '@/pages/OAuthConsentPage.vue'

// header.payload.signature with payload {"session_id":"sid-1"}
const TOKEN = `x.${btoa(JSON.stringify({ session_id: 'sid-1' })).replace(/=+$/, '')}.y`
const CALLBACK = 'https://app.example.test/auth/protosphere/callback'
const DETAILS = {
  authorization_id: 'auth-1',
  redirect_uri: CALLBACK,
  client: { id: 'client-1', name: 'registered-name', uri: '', logo_uri: '' },
  user: { id: 'u1', email: 'member@example.test' },
  scope: 'openid email',
}

function makeRouter() {
  return createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: '/', name: 'landing', component: { render: () => null } },
      { path: '/login', name: 'login', component: { render: () => null } },
      { path: '/oauth/consent', name: 'oauth-consent', component: OAuthConsentPage },
    ],
  })
}

describe('OAuthConsentPage', () => {
  const originalLocation = window.location
  let assign: ReturnType<typeof vi.fn>

  beforeEach(() => {
    vi.clearAllMocks()
    assign = vi.fn()
    Object.defineProperty(window, 'location', {
      value: { ...originalLocation, assign },
      writable: true,
      configurable: true,
    })
    getSession.mockResolvedValue({ data: { session: { access_token: TOKEN } } })
    getAuthorizationDetails.mockResolvedValue({ data: DETAILS, error: null })
    approveAuthorization.mockResolvedValue({ data: { redirect_url: `${CALLBACK}?code=c1&state=s1` }, error: null })
    denyAuthorization.mockResolvedValue({ data: { redirect_url: `${CALLBACK}?error=access_denied&state=s1` }, error: null })
    fetchClientTrust.mockResolvedValue({ trusted: false, name: null })
  })

  afterEach(() => {
    Object.defineProperty(window, 'location', { value: originalLocation, writable: true, configurable: true })
  })

  async function open(query = '?authorization_id=auth-1') {
    const router = makeRouter()
    await router.push(`/oauth/consent${query}`)
    await router.isReady()
    const wrapper = mount(OAuthConsentPage, { global: { plugins: [router] } })
    await flushPromises()
    return { router, wrapper }
  }

  function redirectedTo(): URL {
    expect(assign).toHaveBeenCalledOnce()
    return new URL(assign.mock.calls[0]![0] as string)
  }

  it('approves a trusted app with no prompt and returns with code, state and chat_sid', async () => {
    fetchClientTrust.mockResolvedValue({ trusted: true, name: 'Learn' })
    const { wrapper } = await open()
    expect(fetchClientTrust).toHaveBeenCalledWith('client-1')
    expect(approveAuthorization).toHaveBeenCalledWith('auth-1', { skipBrowserRedirect: true })
    expect(wrapper.find('[data-testid="oauth-consent-allow"]').exists()).toBe(false)
    const url = redirectedTo()
    expect(url.searchParams.get('code')).toBe('c1')
    expect(url.searchParams.get('state')).toBe('s1')
    expect(url.searchParams.get('chat_sid')).toBe('sid-1')
  })

  it('follows a stored consent straight back', async () => {
    getAuthorizationDetails.mockResolvedValue({ data: { redirect_url: `${CALLBACK}?code=c2&state=s2` }, error: null })
    await open()
    expect(fetchClientTrust).not.toHaveBeenCalled()
    expect(approveAuthorization).not.toHaveBeenCalled()
    expect(redirectedTo().searchParams.get('code')).toBe('c2')
  })

  it('asks for an untrusted app, with its name, scopes and who owns the account', async () => {
    fetchClientTrust.mockResolvedValue({ trusted: false, name: 'Learn' })
    const { wrapper } = await open()
    expect(approveAuthorization).not.toHaveBeenCalled()
    expect(wrapper.find('[data-testid="oauth-consent-title"]').text()).toContain('Learn')
    expect(wrapper.find('[data-testid="oauth-consent-scopes"]').text()).toContain('Your email address')
    expect(wrapper.find('[data-testid="oauth-consent-ownership"]').text()).toBe(
      'Learn keeps its own account for you; Protosphere only confirms who you are.',
    )
  })

  it('names an unknown app as registered', async () => {
    const { wrapper } = await open()
    expect(wrapper.find('[data-testid="oauth-consent-title"]').text()).toContain('registered-name')
  })

  it('approves on Allow', async () => {
    const { wrapper } = await open()
    await wrapper.find('[data-testid="oauth-consent-allow"]').trigger('click')
    await flushPromises()
    expect(approveAuthorization).toHaveBeenCalledWith('auth-1', { skipBrowserRedirect: true })
    expect(redirectedTo().searchParams.get('code')).toBe('c1')
  })

  it('denies on Deny', async () => {
    const { wrapper } = await open()
    await wrapper.find('[data-testid="oauth-consent-deny"]').trigger('click')
    await flushPromises()
    expect(denyAuthorization).toHaveBeenCalledWith('auth-1', { skipBrowserRedirect: true })
    expect(redirectedTo().searchParams.get('error')).toBe('access_denied')
  })

  it('shows the expired state for an unknown or expired request', async () => {
    getAuthorizationDetails.mockResolvedValue({
      data: null,
      error: { status: 404, code: 'oauth_authorization_not_found', message: 'authorization not found' },
    })
    const { wrapper } = await open()
    expect(wrapper.find('[data-testid="oauth-consent-expired"]').exists()).toBe(true)
    expect(wrapper.find('a[href="/"]').exists()).toBe(true)
    expect(assign).not.toHaveBeenCalled()
  })

  it('shows the expired state with a way back to the app when Allow comes too late', async () => {
    approveAuthorization.mockResolvedValue({
      data: null,
      error: { status: 404, code: 'oauth_authorization_not_found', message: 'authorization not found' },
    })
    const { wrapper } = await open()
    await wrapper.find('[data-testid="oauth-consent-allow"]').trigger('click')
    await flushPromises()
    expect(wrapper.find('[data-testid="oauth-consent-expired"]').exists()).toBe(true)
    expect(wrapper.find('a[href="https://app.example.test"]').exists()).toBe(true)
  })

  it('shows an error for any other failure', async () => {
    getAuthorizationDetails.mockResolvedValue({ data: null, error: { status: 500, message: 'boom' } })
    const { wrapper } = await open()
    expect(wrapper.find('[data-testid="oauth-consent-error"]').text()).toBe('boom')
  })

  it('shows an error without an authorization_id', async () => {
    const { wrapper } = await open('')
    expect(getAuthorizationDetails).not.toHaveBeenCalled()
    expect(wrapper.find('[data-testid="oauth-consent-error"]').exists()).toBe(true)
  })

  it('sends a signed-out visitor to sign in, then back here', async () => {
    getSession.mockResolvedValue({ data: { session: null } })
    const { router } = await open()
    expect(router.currentRoute.value.name).toBe('login')
    expect(router.currentRoute.value.query.redirect).toBe('/oauth/consent?authorization_id=auth-1')
    expect(getAuthorizationDetails).not.toHaveBeenCalled()
  })
})
