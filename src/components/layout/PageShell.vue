<script setup lang="ts">
// Top navigation plus one scrolling column, for pages without channel and
// member sidebars. AppShell is the shell for conversations.
import { watchEffect } from 'vue'
import CommunitySidebar from '@/components/layout/CommunitySidebar.vue'
import SessionGuard from '@/components/layout/SessionGuard.vue'

const props = defineProps<{ title: string }>()

watchEffect(() => {
  document.title = `${props.title} · Protosphere`
})
</script>

<template>
  <SessionGuard />
  <div class="flex h-screen flex-col overflow-hidden">
    <CommunitySidebar />
    <main class="relative min-h-0 flex-1 overflow-y-auto">
      <div class="mx-auto w-full max-w-3xl px-4 py-8 sm:px-6">
        <slot />
      </div>
    </main>
  </div>
</template>
