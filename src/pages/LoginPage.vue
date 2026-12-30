<script setup lang="ts">
import { ref, watch } from 'vue'
import { useRouter, useRoute } from 'vue-router'
import { useAuth } from '@/composables/useAuth'
import { useSignInMethods } from '@/composables/useSignInMethods'
import { isLocalMode } from '@/lib/backend'
import { useAuthStore } from '@/stores/auth'
import {
  clearLoginRedirect,
  followLoginRedirect,
  resolveLoginRedirect,
} from '@/lib/loginRedirect'
import OAuthButtons from '@/components/auth/OAuthButtons.vue'

const router = useRouter()
const route = useRoute()
const authStore = useAuthStore()
const { login, resetPassword } = useAuth()
const { methods } = useSignInMethods()

const email = ref('')
const password = ref('')
const error = ref('')
const loading = ref(false)
const resetSent = ref(false)
const showResetForm = ref(false)

// Leave /login once signed in, for `?redirect=` (lib/loginRedirect.ts):
// after a password sign-in, and for a visitor who is already signed in.
let leaving = false
function leaveAfterSignIn() {
  if (leaving) return
  leaving = true
  clearLoginRedirect()
  followLoginRedirect(router, resolveLoginRedirect(route.query.redirect))
}

watch(
  () => authStore.isAuthenticated,
  (signedIn) => {
    if (signedIn) leaveAfterSignIn()
  },
  { immediate: true },
)

async function handleLogin() {
  error.value = ''
  loading.value = true
  try {
    await login(email.value, password.value)
    leaveAfterSignIn()
  } catch (e: unknown) {
    error.value = e instanceof Error ? e.message : 'Login failed'
  } finally {
    loading.value = false
  }
}

async function handleResetPassword() {
  error.value = ''
  loading.value = true
  try {
    await resetPassword(email.value)
    resetSent.value = true
  } catch (e: unknown) {
    error.value = e instanceof Error ? e.message : 'Password reset failed'
  } finally {
    loading.value = false
  }
}
</script>

<template>
  <div class="flex min-h-screen items-center justify-center px-4">
    <div class="w-full max-w-md rounded-lg bg-bg-secondary p-8">
      <div class="mb-2 flex items-center gap-2">
        <h1 class="text-2xl font-bold">Welcome back</h1>
        <span
          v-if="isLocalMode"
          class="rounded bg-accent/20 px-2 py-0.5 text-xs text-accent"
        >
          Local mode
        </span>
      </div>
      <p class="mb-6 text-text-secondary">Sign in to your account</p>

      <!-- Error display -->
      <div v-if="error" class="mb-4 rounded bg-red-500/10 px-4 py-3 text-sm text-red-400">
        {{ error }}
      </div>

      <!-- Password reset form -->
      <template v-if="showResetForm && !isLocalMode">
        <div v-if="resetSent" class="mb-4 rounded bg-green-500/10 px-4 py-3 text-sm text-green-400">
          Check your email for a password reset link.
        </div>
        <form v-else @submit.prevent="handleResetPassword" class="space-y-4">
          <div>
            <label for="reset-email" class="mb-1 block text-sm text-text-secondary">Email</label>
            <input
              id="reset-email"
              v-model="email"
              type="email"
              required
              autocomplete="email"
              class="w-full rounded border border-bg-tertiary bg-bg-primary px-3 py-2 text-text-primary outline-none focus:border-accent"
              placeholder="you@example.com"
            />
          </div>
          <button
            type="submit"
            :disabled="loading"
            class="w-full rounded bg-accent py-2 font-medium text-white hover:bg-accent-hover disabled:opacity-50"
          >
            {{ loading ? 'Sending...' : 'Send reset link' }}
          </button>
        </form>
        <button
          @click="showResetForm = false; resetSent = false"
          class="mt-4 text-sm text-accent hover:underline"
        >
          Back to login
        </button>
      </template>

      <!-- Login form -->
      <template v-else>
        <form @submit.prevent="handleLogin" class="space-y-4">
          <div>
            <label for="email" class="mb-1 block text-sm text-text-secondary">Email</label>
            <input
              id="email"
              v-model="email"
              type="email"
              required
              autocomplete="email"
              class="w-full rounded border border-bg-tertiary bg-bg-primary px-3 py-2 text-text-primary outline-none focus:border-accent"
              placeholder="you@example.com"
            />
          </div>
          <div>
            <label for="password" class="mb-1 block text-sm text-text-secondary">Password</label>
            <input
              id="password"
              v-model="password"
              type="password"
              required
              autocomplete="current-password"
              class="w-full rounded border border-bg-tertiary bg-bg-primary px-3 py-2 text-text-primary outline-none focus:border-accent"
              placeholder="Enter your password"
            />
          </div>
          <button
            type="submit"
            :disabled="loading"
            class="w-full rounded bg-accent py-2 font-medium text-white hover:bg-accent-hover disabled:opacity-50"
          >
            {{ loading ? 'Signing in...' : 'Sign in' }}
          </button>
        </form>

        <template v-if="methods.github || methods.google">
          <div class="my-4 flex items-center gap-3">
            <div class="h-px flex-1 bg-bg-tertiary"></div>
            <span class="text-xs text-text-muted">OR</span>
            <div class="h-px flex-1 bg-bg-tertiary"></div>
          </div>

          <OAuthButtons :methods="methods" :redirect="route.query.redirect" @error="error = $event" />
        </template>

        <div class="mt-4 flex items-center justify-between text-sm">
          <button
            v-if="!isLocalMode"
            @click="showResetForm = true"
            class="text-text-secondary hover:text-text-primary"
          >
            Forgot password?
          </button>
          <span v-else></span>
          <router-link :to="{ path: '/register', query: route.query.redirect ? { redirect: route.query.redirect } : {} }" class="text-accent hover:underline">
            Create an account
          </router-link>
        </div>
      </template>
    </div>
  </div>
</template>
