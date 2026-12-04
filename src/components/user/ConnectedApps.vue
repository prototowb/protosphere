<script setup lang="ts">
// Settings → Connected apps: apps this member signs in to with Protosphere
// (PTSPH-213). The app keeps its own account and data either way. Revoking
// stops future sign-ins for an untrusted app; a trusted app is approved again
// without asking, so for it revoking only ends the current grant.
import { ref, onMounted } from 'vue'
import { listConnectedApps, revokeConnectedApp, type ConnectedApp } from '@/lib/oauthApps'
import { describeScopes } from '@/lib/oauthConsent'
import { useToastStore } from '@/stores/toast'

const toastStore = useToastStore()

const apps = ref<ConnectedApp[]>([])
const loading = ref(true)
const loadError = ref('')
const confirming = ref<string | null>(null)
const revoking = ref<string | null>(null)

async function load() {
  loading.value = true
  loadError.value = ''
  try {
    apps.value = await listConnectedApps()
  } catch (e: unknown) {
    loadError.value = e instanceof Error ? e.message : 'Could not load connected apps'
  } finally {
    loading.value = false
  }
}

async function revoke(app: ConnectedApp) {
  revoking.value = app.clientId
  try {
    await revokeConnectedApp(app.clientId)
    apps.value = apps.value.filter((a) => a.clientId !== app.clientId)
    toastStore.show(`${app.name} can no longer sign you in`, 'success')
  } catch (e: unknown) {
    toastStore.show(e instanceof Error ? e.message : 'Could not revoke access', 'error')
  } finally {
    revoking.value = null
    confirming.value = null
  }
}

function formatDate(iso: string): string {
  const d = new Date(iso)
  return Number.isNaN(d.getTime()) ? '' : d.toLocaleDateString()
}

onMounted(load)
</script>

<template>
  <div class="mt-8 border-t border-bg-tertiary pt-6" data-testid="connected-apps">
    <h2 class="mb-1 text-xs font-semibold uppercase tracking-wide text-text-muted">Connected apps</h2>
    <p class="mb-4 text-xs text-text-muted">Apps you sign in to with your Protosphere account.</p>

    <div v-if="loading" class="h-14 animate-pulse rounded-lg bg-bg-primary" />
    <p v-else-if="loadError" class="rounded bg-red-500/10 px-4 py-3 text-sm text-red-400">{{ loadError }}</p>
    <p v-else-if="apps.length === 0" class="rounded-lg bg-bg-primary p-4 text-sm text-text-muted" data-testid="connected-apps-empty">
      You haven't signed in to any apps with Protosphere yet.
    </p>

    <ul v-else class="space-y-3">
      <li v-for="app in apps" :key="app.clientId" class="rounded-lg bg-bg-primary p-4" :data-testid="`connected-app-${app.clientId}`">
        <div class="flex items-start justify-between gap-3">
          <div class="min-w-0">
            <p class="truncate text-sm font-medium text-text-primary">{{ app.name }}</p>
            <p class="text-xs text-text-muted">
              {{ describeScopes(app.scopes.join(' ')).join(' · ') }}
              <template v-if="formatDate(app.grantedAt)"> · since {{ formatDate(app.grantedAt) }}</template>
            </p>
          </div>
          <button
            v-if="confirming !== app.clientId"
            type="button"
            class="flex-shrink-0 rounded-md border border-red-500/30 px-3 py-1.5 text-xs text-red-400 transition-colors hover:bg-red-500/10"
            data-testid="connected-app-revoke"
            @click="confirming = app.clientId"
          >Revoke</button>
        </div>

        <div v-if="confirming === app.clientId" class="mt-3 border-t border-bg-tertiary pt-3">
          <p v-if="app.trusted" class="mb-3 text-xs text-text-secondary" data-testid="connected-app-revoke-copy">
            {{ app.name }} is trusted on this Protosphere, so it can sign you in without asking. Revoking signs it out now; ask an admin to change its trust to stop it signing you in. Your account and data in {{ app.name }} stay with {{ app.name }}.
          </p>
          <p v-else class="mb-3 text-xs text-text-secondary" data-testid="connected-app-revoke-copy">
            Revoking stops signing in to {{ app.name }} with Protosphere. Your account and data in {{ app.name }} stay with {{ app.name }}.
          </p>
          <div class="flex gap-2">
            <button
              type="button"
              :disabled="revoking === app.clientId"
              class="rounded-md bg-red-500/20 px-3 py-1.5 text-xs font-medium text-red-400 transition-colors hover:bg-red-500/30 disabled:opacity-50"
              data-testid="connected-app-revoke-confirm"
              @click="revoke(app)"
            >{{ revoking === app.clientId ? 'Revoking…' : 'Revoke access' }}</button>
            <button
              type="button"
              class="rounded-md border border-bg-tertiary px-3 py-1.5 text-xs text-text-secondary transition-colors hover:bg-bg-hover"
              @click="confirming = null"
            >Cancel</button>
          </div>
        </div>
      </li>
    </ul>
  </div>
</template>
