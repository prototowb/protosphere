<script setup lang="ts">
// Keeps sign-in and sign-out in step with other tabs (PTSPH-160). Mount once
// per page, in its shell.
import { watch } from 'vue'
import { useAuthStore } from '@/stores/auth'
import { useSessionSync } from '@/composables/useSessionSync'

const authStore = useAuthStore()
const { sessionExpired, broadcastLogout, broadcastLogin, dismissExpired } = useSessionSync()

watch(() => authStore.isAuthenticated, (val, prev) => {
  if (prev && !val) broadcastLogout()
  if (!prev && val) broadcastLogin()
})
</script>

<template>
  <div v-if="sessionExpired" class="fixed inset-0 z-50 flex items-center justify-center bg-black/60">
    <div class="rounded-lg bg-bg-secondary p-6 text-center max-w-sm w-full mx-4 shadow-xl">
      <h2 class="text-lg font-bold mb-2">Session Expired</h2>
      <p class="text-sm text-text-secondary mb-4">You were signed out in another tab.</p>
      <button @click="dismissExpired" class="w-full rounded bg-accent py-2 text-sm font-medium text-white hover:bg-accent-hover">
        Sign In Again
      </button>
    </div>
  </div>
</template>
