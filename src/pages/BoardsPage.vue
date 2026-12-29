<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { backend } from '@/lib/backend'
import { useAuthStore } from '@/stores/auth'
import { useBoardAccess } from '@/composables/useBoardAccess'
import PageShell from '@/components/layout/PageShell.vue'
import BoardCard from '@/components/boards/BoardCard.vue'
import EmptyState from '@/components/ui/EmptyState.vue'
import type { BoardSummary } from '@/lib/types'

type Tab = 'published' | 'mine' | 'hidden'

const route = useRoute()
const router = useRouter()
const authStore = useAuthStore()
const { homeSpaceId, isCommunityOwner, canCreate, canModerate, loadAccess } = useBoardAccess()

const boards = ref<BoardSummary[]>([])
const loading = ref(true)
const failed = ref(false)
const ready = ref(false)

const tabs = computed<{ id: Tab; label: string }[]>(() => [
  { id: 'published', label: 'Published' },
  { id: 'mine', label: 'My boards' },
  ...(canModerate(homeSpaceId.value) ? [{ id: 'hidden' as const, label: 'Hidden' }] : []),
])
const tab = computed<Tab>(() => {
  const wanted = route.query.tab as Tab
  return wanted === 'mine' || wanted === 'hidden' ? wanted : 'published'
})

let request = 0
async function load() {
  const current = ++request
  loading.value = true
  failed.value = false
  try {
    const list = tab.value === 'mine' ? await backend.boards.listOwn(authStore.user?.id ?? '')
      : tab.value === 'hidden' ? await backend.boards.listHidden()
        : await backend.boards.listPublished()
    if (current === request) boards.value = list
  } catch {
    if (current === request) failed.value = true
  } finally {
    if (current === request) loading.value = false
  }
}

watch(tab, load, { immediate: true })
onMounted(() => loadAccess().catch(() => {}).finally(() => { ready.value = true }))
</script>

<template>
  <PageShell title="Boards">
    <div class="flex flex-wrap items-start justify-between gap-4">
      <div>
        <h1 class="text-2xl font-bold">Boards</h1>
        <p class="mt-1 text-sm text-text-secondary">Hand-picked sources on one topic, each with a note on why it's worth your time.</p>
      </div>
      <router-link
        v-if="canCreate"
        to="/boards/new"
        class="rounded bg-accent px-4 py-2 text-sm font-medium text-white hover:bg-accent-hover"
      >
        New board
      </router-link>
    </div>

    <p v-if="ready && !canCreate" class="mt-4 rounded-lg bg-bg-secondary p-4 text-sm text-text-secondary">
      <template v-if="homeSpaceId">Join the community's home space to write your own boards.</template>
      <template v-else-if="isCommunityOwner">
        Boards need a home space: its roles decide who may publish.
        <router-link to="/admin/community" class="text-accent hover:underline">Choose it in the community settings</router-link>
      </template>
      <template v-else>Writing boards isn't set up yet. The community owner has to choose a home space first.</template>
    </p>

    <nav class="mt-6 flex gap-1 border-b border-bg-tertiary" aria-label="Boards">
      <router-link
        v-for="t in tabs"
        :key="t.id"
        :to="{ path: '/boards', query: t.id === 'published' ? {} : { tab: t.id } }"
        class="-mb-px border-b-2 px-4 py-2 text-sm"
        :class="tab === t.id ? 'border-accent font-medium text-text-primary' : 'border-transparent text-text-secondary hover:text-text-primary'"
        :aria-current="tab === t.id ? 'page' : undefined"
      >
        {{ t.label }}
      </router-link>
    </nav>

    <div v-if="loading" class="mt-6 space-y-3" aria-busy="true">
      <div v-for="i in 3" :key="i" class="h-28 animate-pulse rounded-lg bg-bg-secondary" />
    </div>
    <EmptyState v-else-if="failed" title="The boards couldn't be loaded" action-label="Try again" @action="load" />
    <EmptyState
      v-else-if="boards.length === 0 && tab === 'mine'"
      title="You haven't written a board yet"
      description="Start one privately. Only you can see it until it's published."
      :action-label="canCreate ? 'New board' : undefined"
      @action="router.push('/boards/new')"
    />
    <EmptyState v-else-if="boards.length === 0" :title="tab === 'hidden' ? 'No hidden boards' : 'No published boards yet'" />
    <ul v-else class="mt-6 space-y-3">
      <li v-for="board in boards" :key="board.id">
        <BoardCard :board="board" :own="tab === 'mine'" />
      </li>
    </ul>
  </PageShell>
</template>
