import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'
import { AUTH_LOADING_TIMEOUT_MS, useAuthStore } from '@/stores/auth'

const SESSION = { user: { id: 'u1', email: 'member@example.test' }, access_token: 't' }

function track(promise: Promise<unknown>): () => boolean {
  let settled = false
  promise.then(() => { settled = true })
  return () => settled
}

async function flushMicrotasks() {
  for (let i = 0; i < 5; i++) await Promise.resolve()
}

describe('auth store: initial auth state', () => {
  beforeEach(() => {
    setActivePinia(createPinia())
  })

  afterEach(() => {
    vi.useRealTimers()
  })

  it('starts loading, signed out', () => {
    const store = useAuthStore()
    expect(store.loading).toBe(true)
    expect(store.isAuthenticated).toBe(false)
  })

  it('whenLoaded resolves at once when the state is already known', async () => {
    const store = useAuthStore()
    store.loading = false
    const settled = track(store.whenLoaded())
    await flushMicrotasks()
    expect(settled()).toBe(true)
  })

  it('whenLoaded waits until loading ends, for every waiter', async () => {
    const store = useAuthStore()
    const first = track(store.whenLoaded())
    const second = track(store.whenLoaded())
    await flushMicrotasks()
    expect(first()).toBe(false)
    expect(second()).toBe(false)

    store.setSession(SESSION)
    store.loading = false
    await flushMicrotasks()
    expect(first()).toBe(true)
    expect(second()).toBe(true)
    expect(store.isAuthenticated).toBe(true)
  })

  it('leaves no timer behind when the state arrives in time', async () => {
    vi.useFakeTimers()
    const store = useAuthStore()
    const waiting = store.whenLoaded()
    store.loading = false
    await waiting
    expect(vi.getTimerCount()).toBe(0)
  })

  it('stops loading, signed out, after the time limit', async () => {
    vi.useFakeTimers()
    const store = useAuthStore()
    const settled = track(store.whenLoaded())

    await vi.advanceTimersByTimeAsync(AUTH_LOADING_TIMEOUT_MS - 1)
    expect(settled()).toBe(false)
    expect(store.loading).toBe(true)

    await vi.advanceTimersByTimeAsync(1)
    expect(settled()).toBe(true)
    expect(store.loading).toBe(false)
    expect(store.isAuthenticated).toBe(false)
  })

  it('accepts a custom time limit', async () => {
    vi.useFakeTimers()
    const store = useAuthStore()
    const settled = track(store.whenLoaded(50))
    await vi.advanceTimersByTimeAsync(50)
    expect(settled()).toBe(true)
  })

  it('still signs the visitor in when the session arrives after the time limit', async () => {
    vi.useFakeTimers()
    const store = useAuthStore()
    const waiting = store.whenLoaded()
    await vi.advanceTimersByTimeAsync(AUTH_LOADING_TIMEOUT_MS)
    await waiting

    store.setSession(SESSION)
    expect(store.isAuthenticated).toBe(true)
  })
})
