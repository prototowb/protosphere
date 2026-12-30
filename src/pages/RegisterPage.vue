<script setup lang="ts">
import { ref, computed, watch, onMounted } from 'vue'
import { useRouter, useRoute } from 'vue-router'
import { useAuth } from '@/composables/useAuth'
import { useSignInMethods } from '@/composables/useSignInMethods'
import { useAuthStore } from '@/stores/auth'
import { isLocalMode, backend } from '@/lib/backend'
import { followLoginRedirect, resolveLoginRedirect } from '@/lib/loginRedirect'
import type { RegistrationMode } from '@/lib/types'
import OAuthButtons from '@/components/auth/OAuthButtons.vue'

const router = useRouter()
const route = useRoute()
const { register } = useAuth()
const { methods } = useSignInMethods()
const authStore = useAuthStore()

// Once signed in, on to `?redirect=` like on /login, for example to an invite
watch(
  () => authStore.isAuthenticated,
  (isAuth) => { if (isAuth) followLoginRedirect(router, resolveLoginRedirect(route.query.redirect)) },
)

const email = ref('')
const username = ref('')
const password = ref('')
const confirmPassword = ref('')
const inviteToken = ref((route.query.inviteToken as string) ?? '')
const error = ref('')
const loading = ref(false)
const confirmationPending = ref(false)
const registrationMode = ref<RegistrationMode>('open')
const pendingApproval = ref(false)

const canRegister = computed(() => !confirmationPending.value && !pendingApproval.value && registrationMode.value !== 'closed')
const providers = computed(() => [methods.value.github && 'GitHub', methods.value.google && 'Google'].filter(Boolean).join(' or '))
const passwordsMatch = computed(() => password.value === confirmPassword.value)
const usernameValid = computed(() => /^[a-zA-Z0-9_]{3,32}$/.test(username.value))

onMounted(async () => {
  try {
    const community = await backend.community.get()
    registrationMode.value = community.registration_mode
  } catch {
    // default to open if community settings unavailable
  }
})

async function handleRegister() {
  error.value = ''

  // Registration mode gate
  if (registrationMode.value === 'closed') {
    error.value = 'Registration is currently closed.'
    return
  }

  if (registrationMode.value === 'invite_only') {
    if (!inviteToken.value.trim()) {
      error.value = 'An invite token is required to register.'
      return
    }
    // Validate invite token
    try {
      const invite = await backend.community_invites.validate(inviteToken.value.trim())
      if (!invite) {
        error.value = 'Invalid or expired invite token.'
        return
      }
    } catch {
      error.value = 'Could not validate invite token.'
      return
    }
  }

  if (!usernameValid.value) {
    error.value = 'Username must be 3-32 characters (letters, numbers, underscores only)'
    return
  }

  if (!passwordsMatch.value) {
    error.value = 'Passwords do not match'
    return
  }

  if (password.value.length < 8) {
    error.value = 'Password must be at least 8 characters'
    return
  }

  loading.value = true
  try {
    const result = await register(email.value, password.value, username.value)

    // For approval mode: mark user as pending
    if (registrationMode.value === 'approval' && !result.needsConfirmation) {
      pendingApproval.value = true
      return
    }

    if (result.needsConfirmation) {
      confirmationPending.value = true
    }

    // If invite mode: consume the invite token
    if (registrationMode.value === 'invite_only' && inviteToken.value && authStore.user?.id) {
      await backend.community_invites.use(inviteToken.value, authStore.user.id).catch(() => {})
    }
    // If no confirmation needed, redirect is handled by the isAuthenticated watcher above
  } catch (e: unknown) {
    error.value = e instanceof Error ? e.message : 'Registration failed'
  } finally {
    loading.value = false
  }
}
</script>

<template>
  <div class="flex min-h-screen items-center justify-center px-4">
    <div class="w-full max-w-md rounded-lg bg-bg-secondary p-8">
      <div class="mb-2 flex items-center gap-2">
        <h1 class="text-2xl font-bold">Create an account</h1>
        <span
          v-if="isLocalMode"
          class="rounded bg-accent/20 px-2 py-0.5 text-xs text-accent"
        >
          Local mode
        </span>
      </div>
      <p class="mb-6 text-text-secondary">Join the community</p>

      <!-- Registration closed -->
      <div v-if="registrationMode === 'closed'" class="rounded bg-red-500/10 px-4 py-4 text-sm text-red-400">
        <p class="font-semibold">Registration is closed</p>
        <p class="mt-1">This community is not accepting new registrations at this time.</p>
      </div>

      <!-- Pending approval -->
      <div v-else-if="pendingApproval" class="rounded bg-accent/10 px-4 py-4 text-sm">
        <p class="font-semibold text-accent">Request submitted</p>
        <p class="mt-1 text-text-secondary">Your registration request is pending admin approval. You'll be notified when your account is activated.</p>
      </div>

      <!-- Email confirmation pending -->
      <div v-else-if="confirmationPending" class="rounded bg-accent/10 px-4 py-4 text-sm">
        <p class="font-semibold text-accent">Check your email</p>
        <p class="mt-1 text-text-secondary">
          We sent a confirmation link to <span class="font-medium text-text-primary">{{ email }}</span>.
          Click it to activate your account, then <router-link to="/login" class="text-accent underline">sign in</router-link>.
        </p>
      </div>

      <!-- Error display -->
      <div v-if="error" class="mb-4 rounded bg-red-500/10 px-4 py-3 text-sm text-red-400">
        {{ error }}
      </div>

      <!-- Registration form -->
      <form v-if="methods.emailSignUp && canRegister" @submit.prevent="handleRegister" class="space-y-4">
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
          <label for="username" class="mb-1 block text-sm text-text-secondary">Username</label>
          <input
            id="username"
            v-model="username"
            type="text"
            required
            autocomplete="username"
            class="w-full rounded border border-bg-tertiary bg-bg-primary px-3 py-2 text-text-primary outline-none focus:border-accent"
            placeholder="cool_username"
          />
          <p v-if="username && !usernameValid" class="mt-1 text-xs text-red-400">
            3-32 characters, letters, numbers, and underscores only
          </p>
        </div>
        <div>
          <label for="password" class="mb-1 block text-sm text-text-secondary">Password</label>
          <input
            id="password"
            v-model="password"
            type="password"
            required
            autocomplete="new-password"
            class="w-full rounded border border-bg-tertiary bg-bg-primary px-3 py-2 text-text-primary outline-none focus:border-accent"
            placeholder="At least 8 characters"
          />
        </div>
        <div>
          <label for="confirm-password" class="mb-1 block text-sm text-text-secondary">Confirm Password</label>
          <input
            id="confirm-password"
            v-model="confirmPassword"
            type="password"
            required
            autocomplete="new-password"
            class="w-full rounded border border-bg-tertiary bg-bg-primary px-3 py-2 text-text-primary outline-none focus:border-accent"
            placeholder="Repeat your password"
          />
          <p v-if="confirmPassword && !passwordsMatch" class="mt-1 text-xs text-red-400">
            Passwords do not match
          </p>
        </div>
        <!-- Invite token field (invite_only mode) -->
        <div v-if="registrationMode === 'invite_only'">
          <label for="invite-token" class="mb-1 block text-sm text-text-secondary">Invite Token</label>
          <input
            id="invite-token"
            v-model="inviteToken"
            type="text"
            required
            class="w-full rounded border border-bg-tertiary bg-bg-primary px-3 py-2 text-text-primary outline-none focus:border-accent"
            placeholder="Enter your invite token"
          />
        </div>
        <button
          type="submit"
          :disabled="loading"
          class="w-full rounded bg-accent py-2 font-medium text-white hover:bg-accent-hover disabled:opacity-50"
        >
          {{ loading ? 'Creating account...' : registrationMode === 'approval' ? 'Request Access' : 'Create account' }}
        </button>
      </form>

      <template v-if="canRegister && providers">
        <div v-if="methods.emailSignUp" class="my-4 flex items-center gap-3">
          <div class="h-px flex-1 bg-bg-tertiary"></div>
          <span class="text-xs text-text-muted">OR</span>
          <div class="h-px flex-1 bg-bg-tertiary"></div>
        </div>
        <p v-else class="mb-4 text-sm text-text-secondary">
          You create your account with {{ providers }}. Your name is taken from there; you can change it afterwards in your settings.
        </p>

        <OAuthButtons :methods="methods" :redirect="route.query.redirect" @error="error = $event" />
      </template>

      <p class="mt-4 text-center text-sm text-text-secondary">
        Already have an account?
        <router-link :to="{ path: '/login', query: route.query.redirect ? { redirect: route.query.redirect } : {} }" class="text-accent hover:underline">Sign in</router-link>
      </p>
    </div>
  </div>
</template>
