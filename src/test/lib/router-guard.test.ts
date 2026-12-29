import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'
import type { RouteLocationNormalized } from 'vue-router'
import { authGuard } from '@/router'
import { AUTH_LOADING_TIMEOUT_MS, useAuthStore } from '@/stores/auth'

function route(name: string, query: Record<string, string> = {}, fullPath = '/', hash = ''): RouteLocationNormalized {
  return { name, query, path: fullPath, fullPath: fullPath + hash, hash } as unknown as RouteLocationNormalized
}

function signIn() {
  useAuthStore().setSession({ user: { id: 'u1', email: 'member@example.test' }, access_token: 't' })
}

/** Whether a promise has settled, checked after pending microtasks have run. */
function track(promise: Promise<unknown>): () => boolean {
  let settled = false
  promise.then(
    () => { settled = true },
    () => { settled = true },
  )
  return () => settled
}

async function flushMicrotasks() {
  for (let i = 0; i < 5; i++) await Promise.resolve()
}

describe('router auth guard', () => {
  const originalLocation = window.location
  let assign: ReturnType<typeof vi.fn>

  beforeEach(() => {
    setActivePinia(createPinia())
    useAuthStore().loading = false
    assign = vi.fn()
    Object.defineProperty(window, 'location', {
      value: { ...originalLocation, assign },
      writable: true,
      configurable: true,
    })
  })

  afterEach(() => {
    Object.defineProperty(window, 'location', { value: originalLocation, writable: true, configurable: true })
  })

  it('sends a signed-out visitor to /login with the page as redirect', async () => {
    expect(await authGuard(route('settings', {}, '/settings'))).toEqual({ name: 'login', query: { redirect: '/settings' } })
  })

  describe('a session in the address', () => {
    const hash = '#access_token=a.b.c&expires_in=3600&refresh_token=r&token_type=bearer'

    it('is removed once the auth state is known', async () => {
      setActivePinia(createPinia())
      const result = authGuard(route('dms', { a: '1' }, '/channels/@me', hash))
      const settled = track(result)
      await flushMicrotasks()
      expect(settled()).toBe(false)
      signIn()
      useAuthStore().loading = false
      expect(await result).toEqual({ path: '/channels/@me', query: { a: '1' }, hash: '', replace: true })
    })

    it('never ends up in the redirect of the login page', async () => {
      const to = await authGuard(route('dms', {}, '/channels/@me', `#provider_token=x${hash.replace('#', '&')}`))
      expect(JSON.stringify(to)).not.toContain('token')
    })

    it('keeps the kind of an email link, and opens that page signed in', async () => {
      signIn()
      const query = { type: 'recovery' }
      expect(await authGuard(route('reset-password', {}, '/reset-password', `${hash}&type=recovery`))).toEqual({ path: '/reset-password', query, hash: '', replace: true })
      expect(await authGuard(route('reset-password', query, '/reset-password'))).toBe(true)
      expect(await authGuard(route('reset-password', {}, '/reset-password'))).toEqual({ name: 'dms' })
    })

    it('leaves other hashes alone', async () => {
      signIn()
      expect(await authGuard(route('dms', {}, '/channels/@me', '#message-1'))).toBe(true)
      expect(await authGuard(route('reset-password', { type: 'recovery' }, '/reset-password', '#error=access_denied&error_code=otp_expired'))).toBe(true)
    })
  })

  it('keeps the OAuth consent request when sending a signed-out visitor to /login', async () => {
    const fullPath = '/oauth/consent?authorization_id=a1'
    expect(await authGuard(route('oauth-consent', { authorization_id: 'a1' }, fullPath))).toEqual({ name: 'login', query: { redirect: fullPath } })
  })

  it('returns a signed-in visitor of /login to the OAuth consent page', async () => {
    signIn()
    expect(await authGuard(route('login', { redirect: '/oauth/consent?authorization_id=a1' }))).toBe('/oauth/consent?authorization_id=a1')
  })

  it('sends a signed-in visitor of /login to an in-app redirect', async () => {
    signIn()
    expect(await authGuard(route('login', { redirect: '/spaces/s1/c1' }))).toBe('/spaces/s1/c1')
  })

  it('sends a signed-in visitor of /login to a sibling app with a full navigation', async () => {
    signIn()
    expect(await authGuard(route('login', { redirect: 'https://typescript.protocode.xyz/' }))).toBe(false)
    expect(assign).toHaveBeenCalledExactlyOnceWith('https://typescript.protocode.xyz/')
  })

  it.each(['https://protocode.xyz.evil.com/', '//evil.com', '/\\evil.com'])(
    'sends a signed-in visitor of /login to the default page for %s',
    async (redirect) => {
      signIn()
      expect(await authGuard(route('login', { redirect }))).toBe('/channels/@me')
      expect(assign).not.toHaveBeenCalled()
    },
  )

  it('sends a signed-in visitor of other public pages to the default page', async () => {
    signIn()
    expect(await authGuard(route('register', { redirect: '/spaces/s1/c1' }))).toEqual({ name: 'dms' })
  })

  it('lets a signed-in visitor through to a protected page', async () => {
    signIn()
    expect(await authGuard(route('settings-profile', {}, '/settings/profile'))).toBe(true)
  })
})

// On a direct load or reload, the session is still being restored when the
// first navigation runs (store `loading` is true).
describe('router auth guard before the initial auth state is known', () => {
  beforeEach(() => {
    setActivePinia(createPinia())
  })

  afterEach(() => {
    vi.useRealTimers()
  })

  it('waits on a protected page until the auth state is known', async () => {
    const result = authGuard(route('settings-profile', {}, '/settings/profile'))
    const settled = track(result)
    await flushMicrotasks()
    expect(settled()).toBe(false)

    useAuthStore().loading = false
    await flushMicrotasks()
    expect(settled()).toBe(true)
  })

  it('sends a signed-out visitor of a deep link to /login once the auth state is known', async () => {
    const result = authGuard(route('settings-profile', {}, '/settings/profile'))
    useAuthStore().loading = false
    expect(await result).toEqual({ name: 'login', query: { redirect: '/settings/profile' } })
  })

  it('lets a signed-in visitor of a deep link through once the session is known', async () => {
    const result = authGuard(route('server-channel', {}, '/spaces/s1/c1'))
    signIn()
    useAuthStore().loading = false
    expect(await result).toBe(true)
  })

  it('keeps the full OAuth consent request for a signed-out visitor', async () => {
    const fullPath = '/oauth/consent?authorization_id=a1'
    const result = authGuard(route('oauth-consent', { authorization_id: 'a1' }, fullPath))
    useAuthStore().loading = false
    expect(await result).toEqual({ name: 'login', query: { redirect: fullPath } })
  })

  it.each(['landing', 'login', 'register', 'reset-password', 'confirm-email', 'join-community', 'auth-bridge', 'not-found', 'error'])(
    'lets the public page %s through without waiting',
    async (name) => {
      const result = authGuard(route(name, {}, '/'))
      const settled = track(result)
      await flushMicrotasks()
      expect(settled()).toBe(true)
      expect(await result).toBe(true)
      expect(useAuthStore().loading).toBe(true)
    },
  )

  it('treats the visitor as signed out when the auth state is not known in time', async () => {
    vi.useFakeTimers()
    const result = authGuard(route('settings-profile', {}, '/settings/profile'))
    const settled = track(result)

    await vi.advanceTimersByTimeAsync(AUTH_LOADING_TIMEOUT_MS - 1)
    expect(settled()).toBe(false)

    await vi.advanceTimersByTimeAsync(1)
    expect(await result).toEqual({ name: 'login', query: { redirect: '/settings/profile' } })
    expect(useAuthStore().loading).toBe(false)
  })

  it('does not wait again after the time limit has passed', async () => {
    vi.useFakeTimers()
    const first = authGuard(route('settings', {}, '/settings'))
    await vi.advanceTimersByTimeAsync(AUTH_LOADING_TIMEOUT_MS)
    await first

    const second = authGuard(route('admin-dashboard', {}, '/admin'))
    const settled = track(second)
    await flushMicrotasks()
    expect(settled()).toBe(true)
    expect(await second).toEqual({ name: 'login', query: { redirect: '/admin' } })
  })
})
