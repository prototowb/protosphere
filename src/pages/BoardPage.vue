<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { backend } from '@/lib/backend'
import { boardErrorMessage, boardPath, groupBySection, hostOf } from '@/lib/boards'
import { formatDate } from '@/lib/formatters'
import { useAuthStore } from '@/stores/auth'
import { useToastStore } from '@/stores/toast'
import { useBoardAccess } from '@/composables/useBoardAccess'
import PageShell from '@/components/layout/PageShell.vue'
import BoardStatusBadge from '@/components/boards/BoardStatusBadge.vue'
import ReportDialog from '@/components/moderation/ReportDialog.vue'
import ConfirmDialog from '@/components/ui/ConfirmDialog.vue'
import EmptyState from '@/components/ui/EmptyState.vue'
import UserAvatar from '@/components/user/UserAvatar.vue'
import type { BoardWithItems, ReportCategory } from '@/lib/types'

const route = useRoute()
const router = useRouter()
const authStore = useAuthStore()
const toastStore = useToastStore()
const { isMember, canModerate, loadAccess } = useBoardAccess()

const board = ref<BoardWithItems | null>(null)
const loading = ref(true)
const failed = ref(false)
const busy = ref(false)
const showReport = ref(false)
const confirmHide = ref(false)

const isOwn = computed(() => !!board.value && board.value.owner_id === authStore.user?.id)
const moderates = computed(() => !!board.value && canModerate(board.value.space_id))
const sections = computed(() => groupBySection(board.value?.items ?? []))

let request = 0
async function load() {
  const current = ++request
  loading.value = true
  failed.value = false
  try {
    const found = await backend.boards.get(route.params.board as string)
    await loadAccess(found?.space_id)
    if (current === request) board.value = found
  } catch {
    if (current === request) failed.value = true
  } finally {
    if (current === request) loading.value = false
  }
}
watch(() => route.params.board, (id) => { if (id) load() }, { immediate: true })

async function run(action: () => Promise<void>, fallback: string) {
  if (busy.value) return
  busy.value = true
  try {
    await action()
  } catch (e: unknown) {
    toastStore.show(boardErrorMessage(e, fallback), 'error')
  } finally {
    busy.value = false
  }
}

const copyBoard = () => run(async () => {
  const id = await backend.boards.copy(board.value!.id)
  toastStore.show('Copied. This board is yours now, and private.', 'success')
  await router.push(`/boards/${id}/edit`)
}, 'The board could not be copied')

const discuss = () => run(async () => {
  const { id, space_id } = board.value!
  const postId = await backend.boards.discuss(id, `About this board: ${window.location.origin}${boardPath(board.value!)}`)
  await router.push(`/spaces/${space_id}/forum/${postId}`)
}, 'The discussion could not be opened')

const copyLink = () => run(async () => {
  await navigator.clipboard.writeText(`${window.location.origin}${boardPath(board.value!)}`)
  toastStore.show('Link copied', 'success')
}, 'The link could not be copied')

const hide = () => run(async () => {
  confirmHide.value = false
  await backend.boards.hide(board.value!.id)
  toastStore.show('Board hidden', 'success')
  await load()
}, 'The board could not be hidden')

const restore = () => run(async () => {
  await backend.boards.restore(board.value!.id)
  toastStore.show('Board is public again', 'success')
  await load()
}, 'The board could not be restored')

const report = (data: { category: ReportCategory; description: string }) => run(async () => {
  showReport.value = false
  await backend.reports.create({
    reporter_id: authStore.user!.id,
    reported_type: 'board',
    reported_id: board.value!.id,
    server_id: board.value!.space_id,
    ...data,
  })
  toastStore.show('Report submitted. Thank you.', 'success')
}, 'The report could not be sent')

const secondary = 'rounded bg-bg-tertiary px-3 py-1.5 text-sm font-medium text-text-primary hover:bg-bg-hover disabled:opacity-50'
</script>

<template>
  <PageShell :title="board?.title ?? 'Board'">
    <router-link to="/boards" class="text-sm text-text-secondary hover:text-text-primary">← All boards</router-link>

    <div v-if="loading && !board" class="mt-6 space-y-4" aria-busy="true">
      <div class="h-9 w-2/3 animate-pulse rounded bg-bg-secondary" />
      <div class="h-20 animate-pulse rounded bg-bg-secondary" />
      <div v-for="i in 3" :key="i" class="h-24 animate-pulse rounded-lg bg-bg-secondary" />
    </div>
    <EmptyState v-else-if="failed" title="The board couldn't be loaded" action-label="Try again" @action="load" />
    <EmptyState v-else-if="!board" title="This board isn't available" description="It may be private, or it no longer exists." />

    <article v-else class="mt-4">
      <header>
        <BoardStatusBadge v-if="board.status !== 'published'" :status="board.status" class="mb-2" />
        <h1 class="break-words text-3xl font-bold">{{ board.title }}</h1>
        <div class="mt-3 flex flex-wrap items-center gap-2 text-sm text-text-secondary">
          <router-link :to="`/u/${board.owner.username}`" class="flex items-center gap-2 hover:text-text-primary">
            <UserAvatar :src="board.owner.avatar_url" :alt="board.owner.display_name" size="xs" />
            <span class="font-medium">{{ board.owner.display_name }}</span>
          </router-link>
          <template v-if="board.published_at">
            <span aria-hidden="true">·</span>
            <span>{{ formatDate(board.published_at) }}</span>
          </template>
          <template v-if="board.copied_from_title">
            <span aria-hidden="true">·</span>
            <span>
              Copied from
              <router-link v-if="board.copied_from" :to="`/boards/${board.copied_from}`" class="text-accent hover:underline">{{ board.copied_from_title }}</router-link>
              <template v-else>{{ board.copied_from_title }}</template>
            </span>
          </template>
        </div>

        <p v-if="board.intro" class="mt-5 whitespace-pre-line break-words leading-relaxed">{{ board.intro }}</p>

        <div class="mt-5 flex flex-wrap gap-2">
          <router-link v-if="isOwn" :to="`/boards/${board.id}/edit`" class="rounded bg-accent px-3 py-1.5 text-sm font-medium text-white hover:bg-accent-hover">
            Edit
          </router-link>
          <template v-if="board.status === 'published'">
            <button v-if="isMember(board.space_id)" type="button" :disabled="busy" :class="secondary" @click="discuss">Discuss</button>
            <button type="button" :disabled="busy" :class="secondary" @click="copyBoard">Copy this board</button>
            <button type="button" :disabled="busy" :class="secondary" @click="copyLink">Copy link</button>
            <button v-if="!isOwn" type="button" :disabled="busy" :class="secondary" @click="showReport = true">Report</button>
          </template>
          <button v-if="moderates && board.status === 'published'" type="button" :disabled="busy" :class="secondary" @click="confirmHide = true">Hide</button>
          <button v-if="moderates && board.status === 'hidden'" type="button" :disabled="busy" :class="secondary" @click="restore">Make public again</button>
        </div>
      </header>

      <p v-if="board.items.length === 0" class="mt-10 text-sm text-text-secondary">No sources yet.</p>
      <section v-for="group in sections" :key="group.section ?? ''" class="mt-10">
        <h2 v-if="group.section" class="mb-3 break-words text-xl font-semibold">{{ group.section }}</h2>
        <ul class="space-y-3">
          <li v-for="item in group.items" :key="item.id" class="rounded-lg bg-bg-secondary p-5">
            <a :href="item.url" target="_blank" rel="noopener noreferrer" class="break-words font-semibold text-accent hover:underline">{{ item.title }}</a>
            <p class="mt-0.5 break-all text-xs text-text-secondary">{{ hostOf(item.url) }}</p>
            <p v-if="item.note" class="mt-2 whitespace-pre-line break-words text-sm leading-relaxed">{{ item.note }}</p>
          </li>
        </ul>
      </section>
    </article>

    <ReportDialog v-if="showReport && board" type="board" :target-id="board.id" :server-id="board.space_id" @report="report" @close="showReport = false" />
    <ConfirmDialog
      v-if="confirmHide"
      title="Hide this board?"
      message="It disappears for everyone except its author and the moderators. You can make it public again later."
      confirm-label="Hide board"
      danger
      @confirm="hide"
      @cancel="confirmHide = false"
    />
  </PageShell>
</template>
