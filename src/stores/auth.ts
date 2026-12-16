import { defineStore } from 'pinia'
import { computed, ref, watch } from 'vue'
import type { AuthUser, AuthSession } from '@/lib/backend/types'

/**
 * How long `whenLoaded()` waits for the initial auth state on a page load
 * (restoring a stored session can mean a token refresh over the network).
 * After that the visitor counts as signed out; a session that arrives later
 * still signs them in.
 */
export const AUTH_LOADING_TIMEOUT_MS = 10_000

export const useAuthStore = defineStore('auth', () => {
  const user = ref<AuthUser | null>(null)
  const session = ref<AuthSession | null>(null)
  /** True until the initial auth state (signed in or not) is known. */
  const loading = ref(true)

  const isAuthenticated = computed(() => !!session.value)

  // Settles once `loading` turns false, however it is set.
  let resolveLoaded!: () => void
  const loaded = new Promise<void>((resolve) => {
    resolveLoaded = resolve
  })
  watch(loading, (isLoading) => {
    if (!isLoading) resolveLoaded()
  }, { flush: 'sync' })

  /**
   * Resolves once the initial auth state is known, or after `timeoutMs`;
   * then loading ends with the visitor signed out.
   */
  function whenLoaded(timeoutMs = AUTH_LOADING_TIMEOUT_MS): Promise<void> {
    if (!loading.value) return Promise.resolve()
    return new Promise<void>((resolve) => {
      const timer = setTimeout(() => {
        loading.value = false
      }, timeoutMs)
      void loaded.then(() => {
        clearTimeout(timer)
        resolve()
      })
    })
  }

  function setSession(newSession: AuthSession | null) {
    session.value = newSession
    user.value = newSession?.user ?? null
  }

  function clear() {
    session.value = null
    user.value = null
  }

  return { user, session, loading, isAuthenticated, whenLoaded, setSession, clear }
})
