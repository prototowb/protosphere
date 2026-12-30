<script setup lang="ts">
import { computed, ref, watch, onMounted } from 'vue'
import { useRouter } from 'vue-router'
import { useCommunityStore } from '@/stores/community'
import { useCommunity } from '@/composables/useCommunity'
import { useToastStore } from '@/stores/toast'
import { useAuthStore } from '@/stores/auth'
import { useServersStore } from '@/stores/servers'
import { useServers } from '@/composables/useServers'
import type { RegistrationMode } from '@/lib/types'

const router = useRouter()
const communityStore = useCommunityStore()
const { fetchCommunity, updateCommunity } = useCommunity()
const toastStore = useToastStore()

const authStore = useAuthStore()
const serversStore = useServersStore()
const { fetchServers } = useServers()

// Editing starts once the current settings are there; they fill the fields.
const loaded = ref(false)
onMounted(() => {
  fetchCommunity()
    .then(() => { loaded.value = true })
    .catch(() => toastStore.show('The settings could not be loaded', 'error'))
  if (serversStore.servers.length === 0) fetchServers().catch(() => {})
})

/** The database accepts changes from the community owner only (migration 064). */
const readOnly = computed(() => {
  const s = communityStore.settings
  return !!s?.setup_complete && s.owner_id !== authStore.user?.id
})

const saving = ref(false)
const name = ref('')
const description = ref('')
const rules = ref('')
const welcomeMessage = ref('')
const registrationMode = ref<RegistrationMode>('open')
const logoUrl = ref('')
const bannerUrl = ref('')
const homeSpaceId = ref('')

watch(
  () => communityStore.settings,
  (s) => {
    if (s) {
      name.value = s.name
      description.value = s.description
      rules.value = s.rules
      welcomeMessage.value = s.welcome_message
      registrationMode.value = s.registration_mode
      logoUrl.value = s.logo_url ?? ''
      bannerUrl.value = s.banner_url ?? ''
      homeSpaceId.value = s.home_space_id ?? ''
    }
  },
  { immediate: true },
)

async function handleSave() {
  saving.value = true
  try {
    await updateCommunity({
      name: name.value.trim(),
      description: description.value.trim(),
      rules: rules.value.trim(),
      welcome_message: welcomeMessage.value.trim(),
      registration_mode: registrationMode.value,
      logo_url: logoUrl.value.trim() || null,
      banner_url: bannerUrl.value.trim() || null,
      home_space_id: homeSpaceId.value || null,
    })
    toastStore.show('Community settings saved', 'success')
  } catch (e: unknown) {
    toastStore.show(e instanceof Error ? e.message : 'Failed to save settings', 'error')
  } finally {
    saving.value = false
  }
}

const REGISTRATION_OPTIONS: { value: RegistrationMode; label: string; desc: string }[] = [
  { value: 'open', label: 'Open', desc: 'Anyone can register' },
  { value: 'approval', label: 'Approval', desc: 'Admin must approve' },
  { value: 'invite_only', label: 'Invite Only', desc: 'Invite code required' },
  { value: 'closed', label: 'Closed', desc: 'No new registrations' },
]
</script>

<template>
  <div class="flex h-screen overflow-hidden bg-bg-primary">
    <!-- Page header -->
    <div class="flex flex-1 flex-col">
      <header class="flex h-14 flex-shrink-0 items-center gap-3 border-b border-bg-tertiary px-6">
        <button
          @click="router.back()"
          class="rounded p-1 text-text-muted hover:bg-bg-hover hover:text-text-primary"
          title="Back"
        >
          <svg class="h-5 w-5" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
            <polyline points="15 18 9 12 15 6"/>
          </svg>
        </button>
        <h1 class="text-lg font-semibold">Community Settings</h1>
      </header>

      <div class="flex-1 overflow-y-auto p-6">
        <fieldset :disabled="!loaded || readOnly" class="mx-auto min-w-0 max-w-2xl space-y-6">
          <p v-if="readOnly" class="rounded-lg bg-bg-secondary p-4 text-sm text-text-secondary">
            Only the community owner can change these settings.
          </p>

          <!-- Identity section -->
          <section>
            <h2 class="mb-4 text-xs font-semibold uppercase tracking-wide text-text-muted">Community Identity</h2>
            <div class="space-y-4 rounded-lg bg-bg-secondary p-4">
              <div>
                <label class="mb-1 block text-sm font-medium text-text-secondary">Community Name</label>
                <input
                  v-model="name"
                  type="text"
                  maxlength="100"
                  class="w-full rounded border border-bg-tertiary bg-bg-primary px-3 py-2 text-text-primary outline-none focus:border-accent"
                  placeholder="My Community"
                />
              </div>
              <div>
                <label class="mb-1 block text-sm font-medium text-text-secondary">Description</label>
                <textarea
                  v-model="description"
                  maxlength="1000"
                  rows="3"
                  class="w-full resize-none rounded border border-bg-tertiary bg-bg-primary px-3 py-2 text-text-primary outline-none focus:border-accent"
                  placeholder="What's this community about?"
                />
              </div>
            </div>
          </section>

          <!-- Branding section -->
          <section>
            <h2 class="mb-4 text-xs font-semibold uppercase tracking-wide text-text-muted">Branding</h2>
            <div class="space-y-4 rounded-lg bg-bg-secondary p-4">

              <!-- Logo URL -->
              <div>
                <label class="mb-1 block text-sm font-medium text-text-secondary">Logo URL</label>
                <div class="flex items-center gap-3">
                  <div class="flex h-12 w-12 flex-shrink-0 items-center justify-center overflow-hidden rounded-lg bg-bg-tertiary">
                    <img v-if="logoUrl" :src="logoUrl" alt="Logo preview" class="h-full w-full object-cover" />
                    <svg v-else class="h-5 w-5 text-text-muted" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
                      <rect x="3" y="3" width="18" height="18" rx="2"/><circle cx="8.5" cy="8.5" r="1.5"/><polyline points="21 15 16 10 5 21"/>
                    </svg>
                  </div>
                  <input
                    v-model="logoUrl"
                    type="url"
                    placeholder="https://example.com/logo.png"
                    class="flex-1 rounded border border-bg-tertiary bg-bg-primary px-3 py-2 text-text-primary outline-none focus:border-accent"
                  />
                </div>
                <p class="mt-1 text-xs text-text-muted">Shown in the top bar. Recommended: square image.</p>
              </div>

              <!-- Banner URL -->
              <div>
                <label class="mb-1 block text-sm font-medium text-text-secondary">Banner URL</label>
                <div v-if="bannerUrl" class="mb-2 h-20 overflow-hidden rounded-lg">
                  <img :src="bannerUrl" alt="Banner preview" class="h-full w-full object-cover" />
                </div>
                <input
                  v-model="bannerUrl"
                  type="url"
                  placeholder="https://example.com/banner.png"
                  class="w-full rounded border border-bg-tertiary bg-bg-primary px-3 py-2 text-text-primary outline-none focus:border-accent"
                />
                <p class="mt-1 text-xs text-text-muted">Wide banner image. Used as background on the landing page.</p>
              </div>

            </div>
          </section>

          <!-- Registration section -->
          <section>
            <h2 class="mb-4 text-xs font-semibold uppercase tracking-wide text-text-muted">Registration</h2>
            <div class="rounded-lg bg-bg-secondary p-4">
              <label class="mb-2 block text-sm font-medium text-text-secondary">Registration Mode</label>
              <div class="grid grid-cols-2 gap-2 sm:grid-cols-4">
                <label
                  v-for="opt in REGISTRATION_OPTIONS"
                  :key="opt.value"
                  class="cursor-pointer rounded border p-3 text-center transition-colors"
                  :class="registrationMode === opt.value ? 'border-accent bg-accent/10' : 'border-bg-tertiary hover:border-bg-hover'"
                >
                  <input v-model="registrationMode" type="radio" :value="opt.value" class="sr-only" />
                  <p class="text-sm font-medium">{{ opt.label }}</p>
                  <p class="mt-0.5 text-[11px] text-text-muted">{{ opt.desc }}</p>
                </label>
              </div>
            </div>
          </section>

          <!-- Home space section -->
          <section>
            <h2 class="mb-4 text-xs font-semibold uppercase tracking-wide text-text-muted">New Members and Boards</h2>
            <div class="rounded-lg bg-bg-secondary p-4">
              <label for="home-space" class="mb-1 block text-sm font-medium text-text-secondary">Home Space</label>
              <select
                id="home-space"
                v-model="homeSpaceId"
                class="w-full rounded border border-bg-tertiary bg-bg-primary px-3 py-2 text-text-primary outline-none focus:border-accent"
              >
                <option value="">None: nobody joins a space by default or can publish boards</option>
                <option v-for="s in serversStore.servers" :key="s.id" :value="s.id">{{ s.name }}</option>
              </select>
              <p class="mt-1 text-xs text-text-muted">
                New accounts join this space by themselves if it is public and registration is open. Existing accounts are left alone.
              </p>
              <p class="mt-1 text-xs text-text-muted">
                Only roles in this space decide who may publish boards. Give a role the "Publish Boards" permission in the space's settings.
              </p>
            </div>
          </section>

          <!-- Rules section -->
          <section>
            <h2 class="mb-4 text-xs font-semibold uppercase tracking-wide text-text-muted">Community Rules</h2>
            <div class="rounded-lg bg-bg-secondary p-4">
              <textarea
                v-model="rules"
                maxlength="5000"
                rows="6"
                class="w-full resize-none rounded border border-bg-tertiary bg-bg-primary px-3 py-2 text-sm text-text-primary outline-none focus:border-accent"
                placeholder="1. Be respectful&#10;2. No spam&#10;..."
              />
              <p class="mt-1 text-xs text-text-muted">Shown to new members during onboarding.</p>
            </div>
          </section>

          <!-- Welcome message section -->
          <section>
            <h2 class="mb-4 text-xs font-semibold uppercase tracking-wide text-text-muted">Welcome Message</h2>
            <div class="rounded-lg bg-bg-secondary p-4">
              <textarea
                v-model="welcomeMessage"
                maxlength="2000"
                rows="4"
                class="w-full resize-none rounded border border-bg-tertiary bg-bg-primary px-3 py-2 text-sm text-text-primary outline-none focus:border-accent"
                placeholder="Welcome to our community! We're glad you're here."
              />
              <p class="mt-1 text-xs text-text-muted">Displayed to new members after joining.</p>
            </div>
          </section>

          <!-- Save button -->
          <div class="flex justify-end">
            <button
              @click="handleSave"
              :disabled="saving || !loaded || readOnly"
              class="rounded bg-accent px-6 py-2 text-sm font-medium text-white hover:bg-accent-hover disabled:opacity-50"
            >
              {{ saving ? 'Saving…' : 'Save Changes' }}
            </button>
          </div>

        </fieldset>
      </div>
    </div>
  </div>
</template>
