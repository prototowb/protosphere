/** The sign-up page of a hosted instance: which ways it offers, and where it leads. */
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { flushPromises, mount } from '@vue/test-utils'
import { createRouter, createMemoryHistory } from 'vue-router'
import { createPinia, setActivePinia } from 'pinia'
import { useAuthStore } from '@/stores/auth'
import { takeLoginRedirect } from '@/lib/loginRedirect'

const { community, methods, loginWithOAuth } = vi.hoisted(() => ({ community: vi.fn(), methods: vi.fn(), loginWithOAuth: vi.fn() }))
vi.mock('@/lib/backend', () => ({
  isLocalMode: false,
  backend: { auth: { signInMethods: methods }, community: { get: community }, community_invites: {} },
}))
vi.mock('@/composables/useAuth', () => ({ useAuth: () => ({ register: vi.fn(), loginWithOAuth }) }))

import RegisterPage from '@/pages/RegisterPage.vue'

async function open(address: string, offered: object, registration_mode = 'open') {
  methods.mockResolvedValue({ github: true, google: false, emailSignUp: false, ...offered })
  community.mockResolvedValue({ registration_mode })
  const pinia = createPinia()
  setActivePinia(pinia)
  const empty = { render: () => null }
  const router = createRouter({
    history: createMemoryHistory(),
    routes: ['/register', '/login', '/channels/@me', '/invite/:code'].map((path) => ({ path, component: empty })),
  })
  await router.push(address)
  const page = mount(RegisterPage, { global: { plugins: [router, pinia] } })
  await flushPromises()
  return { page, router }
}

describe('RegisterPage on a hosted instance', () => {
  beforeEach(() => {
    vi.clearAllMocks()
    window.sessionStorage.clear()
  })

  it('offers GitHub only, as long as confirmation mails do not arrive', async () => {
    const { page } = await open('/register', {})
    expect(page.text()).toContain('You create your account with GitHub.')
    expect(page.find('form').exists()).toBe(false)
    expect(page.findAll('button').map((b) => b.text())).toEqual(['Continue with GitHub'])
  })

  it('offers everything that works', async () => {
    const { page } = await open('/register', { google: true, emailSignUp: true })
    expect(page.find('form').exists()).toBe(true)
    expect(page.text()).toContain('Continue with Google')
  })

  it('offers nothing while registration is closed', async () => {
    const { page } = await open('/register', { emailSignUp: true }, 'closed')
    expect(page.text()).toContain('Registration is closed')
    expect(page.findAll('button')).toHaveLength(0)
  })

  it('keeps the invite link: across GitHub, back to /login, and once signed in', async () => {
    const { page, router } = await open('/register?redirect=/invite/abc', {})
    expect(page.find('a[href^="/login"]').attributes('href')).toBe('/login?redirect=/invite/abc')
    await page.find('button').trigger('click')
    expect(loginWithOAuth).toHaveBeenCalledWith('github')
    expect(takeLoginRedirect()?.href).toBe('/invite/abc')
    useAuthStore().setSession({ user: { id: 'u1', email: 'new@example.test' }, access_token: 'token' })
    await flushPromises()
    expect(router.currentRoute.value.path).toBe('/invite/abc')
  })
})
