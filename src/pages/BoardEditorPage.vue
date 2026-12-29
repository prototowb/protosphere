<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, ref, useTemplateRef, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { backend } from '@/lib/backend'
import {
  BOARD_LIMITS, boardErrorMessage, boardPath, draftsToItems, isBlankItem, itemProblems, itemsToDrafts, moveItem, publishRequirements,
  type BoardItemDraft,
} from '@/lib/boards'
import { useAuthStore } from '@/stores/auth'
import { useToastStore } from '@/stores/toast'
import { useBoardAccess } from '@/composables/useBoardAccess'
import PageShell from '@/components/layout/PageShell.vue'
import BoardItemFields from '@/components/boards/BoardItemFields.vue'
import BoardPublishPanel from '@/components/boards/BoardPublishPanel.vue'
import BoardStatusBadge from '@/components/boards/BoardStatusBadge.vue'
import ConfirmDialog from '@/components/ui/ConfirmDialog.vue'
import EmptyState from '@/components/ui/EmptyState.vue'
import type { Board } from '@/lib/types'

const route = useRoute()
const router = useRouter()
const authStore = useAuthStore()
const toastStore = useToastStore()
const { homeSpaceId, canCreate, canPublish, loadAccess } = useBoardAccess()

const board = ref<Board | null>(null)
const title = ref('')
const intro = ref('')
const items = ref<BoardItemDraft[]>([])
const saved = ref('')

const state = ref<'loading' | 'ready' | 'missing' | 'failed'>('loading')
const busy = ref(false)
const showProblems = ref(false)
const confirmDelete = ref(false)
const itemFields = useTemplateRef<InstanceType<typeof BoardItemFields>[]>('itemFields')

const filledItems = computed(() => items.value.filter((i) => !isBlankItem(i)))
const snapshot = computed(() => JSON.stringify([title.value.trim(), intro.value.trim(), draftsToItems(filledItems.value)]))
const dirty = computed(() => state.value === 'ready' && snapshot.value !== saved.value)
const sectionNames = computed(() => [...new Set(items.value.map((i) => i.section.trim()).filter(Boolean))])
const mayPublish = computed(() => canPublish(board.value?.space_id ?? homeSpaceId.value))
/** Published, but the permission is gone: the database refuses changes. */
const locked = computed(() => board.value?.status === 'published' && !mayPublish.value)

async function load() {
  // After the first save of a new board the address changes to its own.
  const id = route.params.board as string | undefined
  if (id && id === board.value?.id) return
  state.value = 'loading'
  board.value = null
  try {
    const found = id ? await backend.boards.get(id) : null
    await loadAccess(found?.space_id)
    if (id ? found?.owner_id !== authStore.user?.id : !canCreate.value) {
      state.value = 'missing'
      return
    }
    board.value = found
    title.value = found?.title ?? ''
    intro.value = found?.intro ?? ''
    items.value = itemsToDrafts(found?.items ?? [])
    if (!found) addItem(false)
    saved.value = snapshot.value
    showProblems.value = false
    state.value = 'ready'
  } catch {
    state.value = 'failed'
  }
}
watch(() => route.params.board, load, { immediate: true })

function addItem(focus = true) {
  const last = items.value[items.value.length - 1]
  items.value.push({ id: crypto.randomUUID(), url: '', title: '', note: '', section: last?.section ?? '' })
  if (focus) nextTick(() => itemFields.value?.[items.value.length - 1]?.focus())
}

/** Stores everything. False if something is missing; throws if the server refuses. */
async function store(): Promise<boolean> {
  if (!title.value.trim() || filledItems.value.some((i) => Object.keys(itemProblems(i)).length > 0)) {
    showProblems.value = true
    toastStore.show('Some fields need your attention', 'warning')
    return false
  }
  // A published board has to stay complete; the database refuses it otherwise.
  const missing = board.value?.status === 'published' && publishRequirements(intro.value, filledItems.value).find((r) => !r.met)
  if (missing) {
    toastStore.show(`This board is public, so it needs: ${missing.label.toLowerCase()}`, 'warning')
    return false
  }
  // Typing goes on while the requests run: what is sent now counts as saved,
  // and the fields are left alone.
  const sent = snapshot.value
  const texts = { title: title.value.trim(), intro: intro.value.trim() }
  const rows = draftsToItems(filledItems.value)
  board.value ??= await backend.boards.create({ space_id: homeSpaceId.value!, title: texts.title })
  const id = board.value.id
  await backend.boards.saveItems(id, rows)
  board.value = { ...board.value, ...(await backend.boards.update(id, texts)) }
  saved.value = sent
  showProblems.value = false
  return true
}

async function run(action: () => Promise<void>, fallback: string) {
  if (busy.value) return
  busy.value = true
  try {
    await action()
  } catch (e: unknown) {
    toastStore.show(boardErrorMessage(e, fallback), 'error')
  } finally {
    // A new board keeps its row even if a later step failed.
    if (board.value && route.name === 'board-new') await router.replace(`/boards/${board.value.id}/edit`)
    busy.value = false
  }
}

const save = () => run(async () => {
  if (await store()) toastStore.show('Saved', 'success')
}, 'The board could not be saved')

const publish = (slug: string) => run(async () => {
  if (!(await store())) return
  const address = await backend.boards.publish(board.value!.id, slug)
  board.value = { ...board.value!, status: 'published', slug: address }
  toastStore.show('Published', 'success')
  await router.push(boardPath(board.value))
}, 'The board could not be published')

const unpublish = () => run(async () => {
  await backend.boards.unpublish(board.value!.id)
  board.value = { ...board.value!, status: 'private' }
  toastStore.show('The board is private again', 'success')
}, 'The board could not be made private')

const remove = () => run(async () => {
  confirmDelete.value = false
  await backend.boards.delete(board.value!.id)
  saved.value = snapshot.value
  toastStore.show('Board deleted', 'success')
  await router.push('/boards?tab=mine')
}, 'The board could not be deleted')

// ── Unsaved changes ─────────────────────────────────────────────────────────
const leaveAnswer = ref<((leave: boolean) => void) | null>(null)
// Not onBeforeRouteLeave: it stays with /boards/new when the first save moves
// this same page on to /boards/:board/edit.
const stopGuard = router.beforeEach(async (to) => {
  const stays = to.name === 'board-edit' && to.params.board === board.value?.id
  // Signed out in another tab: there's nothing left to save.
  if (stays || !dirty.value || !authStore.isAuthenticated) return true
  const leave = await new Promise<boolean>((resolve) => { leaveAnswer.value = resolve })
  leaveAnswer.value = null
  return leave
})
function onBeforeUnload(event: BeforeUnloadEvent) {
  if (dirty.value) event.preventDefault()
}
onMounted(() => window.addEventListener('beforeunload', onBeforeUnload))
onBeforeUnmount(() => {
  stopGuard()
  window.removeEventListener('beforeunload', onBeforeUnload)
})

const field = 'w-full rounded border border-bg-tertiary bg-bg-secondary px-3 py-2 text-text-primary outline-none focus:border-accent'
</script>

<template>
  <PageShell :title="board ? `Edit: ${board.title}` : 'New board'">
    <router-link :to="board ? boardPath(board) : '/boards'" class="text-sm text-text-secondary hover:text-text-primary">
      ← {{ board ? 'View board' : 'All boards' }}
    </router-link>

    <div v-if="state === 'loading'" class="mt-6 space-y-4" aria-busy="true">
      <div class="h-10 animate-pulse rounded bg-bg-secondary" />
      <div class="h-28 animate-pulse rounded bg-bg-secondary" />
      <div class="h-56 animate-pulse rounded-lg bg-bg-secondary" />
    </div>
    <EmptyState v-else-if="state === 'failed'" title="The board couldn't be loaded" action-label="Try again" @action="load" />
    <EmptyState v-else-if="state === 'missing'" title="You can't edit this board" description="Only its author can, and new boards need the community's home space." />

    <form v-else class="mt-4" novalidate @submit.prevent="save">
      <div class="flex items-center gap-3">
        <h1 class="text-2xl font-bold">{{ board ? 'Edit board' : 'New board' }}</h1>
        <BoardStatusBadge v-if="board" :status="board.status" />
      </div>
      <p v-if="locked" class="mt-4 rounded-lg bg-bg-secondary p-4 text-sm text-text-secondary">
        You no longer have the permission to change a published board. Make it private again to keep working on it.
      </p>

      <fieldset :disabled="locked" class="mt-6 min-w-0 disabled:opacity-60">
        <label for="board-title" class="mb-1 block text-sm font-medium text-text-secondary">Title</label>
        <input
          id="board-title" v-model="title" type="text" :maxlength="BOARD_LIMITS.title" :class="[field, 'text-lg font-semibold']"
          :aria-invalid="showProblems && !title.trim()" aria-describedby="board-title-problem"
        />
        <p id="board-title-problem" class="mt-1 text-xs text-danger">{{ showProblems && !title.trim() ? 'Add a title' : '' }}</p>

        <label for="board-intro" class="mb-1 mt-4 block text-sm font-medium text-text-secondary">Introduction</label>
        <textarea
          id="board-intro" v-model="intro" rows="4" :maxlength="BOARD_LIMITS.intro" :class="[field, 'resize-y text-sm']"
          placeholder="Who is this for, and what will they know afterwards?"
        />

        <h2 class="mb-1 mt-8 text-lg font-semibold">Sources</h2>
        <p class="mb-3 text-sm text-text-secondary">Sources with the same section are shown together under its name.</p>
        <datalist id="board-sections"><option v-for="s in sectionNames" :key="s" :value="s" /></datalist>
        <ol class="space-y-3">
          <BoardItemFields
            v-for="(item, index) in items" :key="item.id" ref="itemFields" :model-value="item" :index="index" :total="items.length"
            :show-problems="showProblems && !isBlankItem(item)" section-list-id="board-sections"
            @update:model-value="items[index] = $event" @move="items = moveItem(items, index, $event)" @remove="items.splice(index, 1)"
          />
        </ol>
        <button
          type="button" :disabled="items.length >= BOARD_LIMITS.maxItems"
          class="mt-3 w-full rounded-lg border border-dashed border-bg-tertiary py-3 text-sm font-medium text-text-secondary hover:border-accent hover:text-text-primary disabled:opacity-50"
          @click="addItem()"
        >
          Add a source
        </button>
      </fieldset>

      <div class="sticky bottom-0 mt-6 flex flex-wrap items-center gap-3 border-t border-bg-tertiary bg-bg-primary py-4">
        <button type="submit" :disabled="busy || locked || !dirty" class="rounded bg-accent px-5 py-2 text-sm font-medium text-white hover:bg-accent-hover disabled:opacity-50">
          {{ busy ? 'Working…' : 'Save' }}
        </button>
        <span class="text-sm text-text-secondary" role="status">{{ dirty ? 'Unsaved changes' : board ? 'All changes saved' : '' }}</span>
        <button v-if="board" type="button" :disabled="busy" class="ml-auto rounded px-3 py-2 text-sm text-danger hover:bg-danger/10 disabled:opacity-50" @click="confirmDelete = true">
          Delete board
        </button>
      </div>

      <BoardPublishPanel
        class="mt-4" :board="board" :title="title" :intro="intro" :items="filledItems" :can-publish="mayPublish" :busy="busy"
        @publish="publish" @unpublish="unpublish"
      />
    </form>

    <ConfirmDialog
      v-if="confirmDelete" title="Delete this board?" message="The board and its notes are deleted for good. Copies that others made stay."
      confirm-label="Delete board" danger @confirm="remove" @cancel="confirmDelete = false"
    />
    <ConfirmDialog
      v-if="leaveAnswer" title="Leave without saving?" message="Your last changes to this board aren't saved yet."
      confirm-label="Leave" danger @confirm="leaveAnswer(true)" @cancel="leaveAnswer(false)"
    />
  </PageShell>
</template>
