<script setup lang="ts">
import { computed, ref } from 'vue'
import { BOARD_LIMITS, itemProblems, type BoardItemDraft } from '@/lib/boards'

const props = defineProps<{
  index: number
  total: number
  /** Show problems of untouched fields too, after a failed save. */
  showProblems: boolean
  sectionListId: string
}>()
const item = defineModel<BoardItemDraft>({ required: true })
const emit = defineEmits<{ move: [to: number]; remove: [] }>()

const urlEl = ref<HTMLInputElement | null>(null)
const touched = ref({ url: false, title: false })
const problems = computed(() => itemProblems(item.value))
const urlProblem = computed(() => (touched.value.url && item.value.url) || props.showProblems ? problems.value.url : undefined)
const titleProblem = computed(() => props.showProblems ? problems.value.title : undefined)

const set = (field: keyof BoardItemDraft, event: Event) => {
  item.value = { ...item.value, [field]: (event.target as HTMLInputElement).value }
}
const id = (field: string) => `${item.value.id}-${field}`

const field = 'w-full rounded border border-bg-tertiary bg-bg-primary px-3 py-2 text-sm text-text-primary outline-none focus:border-accent'
const label = 'mb-1 block text-sm font-medium text-text-secondary'
const tool = 'rounded p-1.5 text-text-secondary hover:bg-bg-hover hover:text-text-primary disabled:opacity-30'

defineExpose({ focus: () => urlEl.value?.focus() })
</script>

<template>
  <li class="rounded-lg bg-bg-secondary p-4" :aria-label="`Source ${index + 1}`">
    <div class="mb-3 flex items-center justify-between">
      <span class="text-sm font-semibold">Source {{ index + 1 }}</span>
      <div class="flex gap-1">
        <button type="button" :class="tool" :disabled="index === 0" :aria-label="`Move source ${index + 1} up`" title="Move up" @click="emit('move', index - 1)">
          <svg class="h-4 w-4" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><polyline points="18 15 12 9 6 15"/></svg>
        </button>
        <button type="button" :class="tool" :disabled="index === total - 1" :aria-label="`Move source ${index + 1} down`" title="Move down" @click="emit('move', index + 1)">
          <svg class="h-4 w-4" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><polyline points="6 9 12 15 18 9"/></svg>
        </button>
        <button type="button" :class="tool" :aria-label="`Remove source ${index + 1}`" title="Remove" @click="emit('remove')">
          <svg class="h-4 w-4" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg>
        </button>
      </div>
    </div>

    <div class="space-y-3">
      <div>
        <label :for="id('url')" :class="label">Link</label>
        <input
          :id="id('url')" ref="urlEl" :value="item.url" type="url" inputmode="url" placeholder="https://" :maxlength="BOARD_LIMITS.url" :class="field"
          :aria-invalid="!!urlProblem" :aria-describedby="urlProblem ? id('url-problem') : undefined"
          @input="set('url', $event)" @blur="touched.url = true"
        />
        <p v-if="urlProblem" :id="id('url-problem')" class="mt-1 text-xs text-danger">{{ urlProblem }}</p>
      </div>
      <div class="grid gap-3 sm:grid-cols-3">
        <div class="sm:col-span-2">
          <label :for="id('title')" :class="label">Title</label>
          <input
            :id="id('title')" :value="item.title" type="text" :maxlength="BOARD_LIMITS.itemTitle" :class="field"
            :aria-invalid="!!titleProblem" :aria-describedby="titleProblem ? id('title-problem') : undefined"
            @input="set('title', $event)"
          />
          <p v-if="titleProblem" :id="id('title-problem')" class="mt-1 text-xs text-danger">{{ titleProblem }}</p>
        </div>
        <div>
          <label :for="id('section')" :class="label">Section <span class="font-normal">(optional)</span></label>
          <input :id="id('section')" :value="item.section" type="text" :maxlength="BOARD_LIMITS.section" :list="sectionListId" :class="field" @input="set('section', $event)" />
        </div>
      </div>
      <div>
        <label :for="id('note')" :class="label">Why is it here?</label>
        <textarea :id="id('note')" :value="item.note" rows="2" :maxlength="BOARD_LIMITS.note" :class="[field, 'resize-y']" @input="set('note', $event)" />
      </div>
    </div>
  </li>
</template>
