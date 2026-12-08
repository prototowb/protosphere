<script setup lang="ts">
// Sign in to apps with Protosphere: the OAuth consent page (PTSPH-213).
// See lib/oauthConsent.ts for the decision rules.
import { ref, computed, onMounted } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { supabase } from '@/lib/supabase'
import { sessionIdOfToken } from '@/lib/singleSignOut'
import { fetchClientTrust } from '@/lib/oauthApps'
import {
  appOrigin,
  classifyConsentError,
  decideConsent,
  describeScopes,
  withChatSessionId,
  type ConsentDetails,
} from '@/lib/oauthConsent'

const route = useRoute()
const router = useRouter()

const state = ref<'loading' | 'prompt' | 'working' | 'expired' | 'error'>('loading')
const error = ref('')
const details = ref<ConsentDetails | null>(null)
const appName = ref('')
let sid: string | null = null

const scopes = computed(() => (details.value ? describeScopes(details.value.scope) : []))
const backToApp = computed(() => appOrigin(details.value?.redirect_uri))

function fail(err: { code?: string; status?: number; message?: string } | null | undefined, fallback: string) {
  if (classifyConsentError(err) === 'expired') {
    state.value = 'expired'
    return
  }
  error.value = err?.message || fallback
  state.value = 'error'
}

function leave(url: string) {
  window.location.assign(withChatSessionId(url, sid))
}

async function decide(approve: boolean, authorizationId: string) {
  if (!supabase) return
  state.value = 'working'
  const res = approve
    ? await supabase.auth.oauth.approveAuthorization(authorizationId, { skipBrowserRedirect: true })
    : await supabase.auth.oauth.denyAuthorization(authorizationId, { skipBrowserRedirect: true })
  if (res.error || !res.data) return fail(res.error, 'Could not finish signing in')
  leave(res.data.redirect_url)
}

onMounted(async () => {
  const authorizationId = typeof route.query.authorization_id === 'string' ? route.query.authorization_id : ''
  if (!authorizationId || !supabase) return fail(null, 'This sign-in link is incomplete.')

  const { data } = await supabase.auth.getSession()
  if (!data.session) {
    // Sign in first, then come back here (lib/loginRedirect.ts).
    router.replace({ name: 'login', query: { redirect: route.fullPath } })
    return
  }
  sid = sessionIdOfToken(data.session.access_token)

  const res = await supabase.auth.oauth.getAuthorizationDetails(authorizationId)
  if (res.error || !res.data) return fail(res.error, 'This sign-in request is not valid.')

  if (!('authorization_id' in res.data)) return leave(res.data.redirect_url)

  const trust = await fetchClientTrust(res.data.client.id)
  const step = decideConsent(res.data, trust)
  if (step.kind === 'redirect') return leave(step.url)
  if (step.kind === 'approve') return decide(true, step.authorizationId)
  details.value = step.details
  appName.value = step.appName
  state.value = 'prompt'
})
</script>

<template>
  <div class="flex min-h-screen items-center justify-center px-4">
    <div class="w-full max-w-md rounded-lg bg-bg-secondary p-8">
      <div v-if="state === 'loading' || state === 'working'" class="flex flex-col items-center gap-4 py-8" data-testid="oauth-consent-loading">
        <div class="h-8 w-8 animate-spin rounded-full border-2 border-accent border-t-transparent" />
        <p class="text-text-secondary">Continuing…</p>
      </div>

      <template v-else-if="state === 'prompt' && details">
        <h1 class="mb-1 text-2xl font-bold" data-testid="oauth-consent-title">Sign in to {{ appName }} with Protosphere?</h1>
        <p class="mb-4 text-sm text-text-secondary">
          Signed in as <span class="font-medium text-text-primary">{{ details.user.email }}</span>
        </p>

        <p class="mb-2 text-sm text-text-secondary">{{ appName }} will get:</p>
        <ul class="mb-4 list-disc space-y-1 pl-5 text-sm text-text-primary" data-testid="oauth-consent-scopes">
          <li v-for="line in scopes" :key="line">{{ line }}</li>
        </ul>

        <p class="mb-6 rounded bg-bg-primary px-3 py-2 text-sm text-text-secondary" data-testid="oauth-consent-ownership">
          {{ appName }} keeps its own account for you; Protosphere only confirms who you are.
        </p>

        <div class="flex gap-2">
          <button
            type="button"
            class="flex-1 rounded bg-accent py-2 font-medium text-white transition-colors hover:bg-accent-hover"
            data-testid="oauth-consent-allow"
            @click="decide(true, details.authorization_id)"
          >Allow</button>
          <button
            type="button"
            class="flex-1 rounded border border-bg-tertiary py-2 font-medium text-text-secondary transition-colors hover:bg-bg-hover"
            data-testid="oauth-consent-deny"
            @click="decide(false, details.authorization_id)"
          >Deny</button>
        </div>
      </template>

      <template v-else-if="state === 'expired'">
        <h1 class="mb-2 text-xl font-bold" data-testid="oauth-consent-expired">This sign-in request has expired</h1>
        <p class="mb-6 text-sm text-text-secondary">
          Sign-in requests are valid for 10 minutes and can be used once. Go back to the app and start signing in again.
        </p>
        <div class="flex gap-2">
          <a v-if="backToApp" :href="backToApp" class="flex-1 rounded bg-accent py-2 text-center font-medium text-white hover:bg-accent-hover">Back to {{ appName }}</a>
          <RouterLink to="/" class="flex-1 rounded border border-bg-tertiary py-2 text-center font-medium text-text-secondary hover:bg-bg-hover">Go to Protosphere</RouterLink>
        </div>
      </template>

      <template v-else>
        <h1 class="mb-2 text-xl font-bold">Couldn't continue</h1>
        <p class="mb-6 rounded bg-red-500/10 px-4 py-3 text-sm text-red-400" data-testid="oauth-consent-error">{{ error }}</p>
        <RouterLink to="/" class="block w-full rounded border border-bg-tertiary py-2 text-center font-medium text-text-secondary hover:bg-bg-hover">Go to Protosphere</RouterLink>
      </template>
    </div>
  </div>
</template>
