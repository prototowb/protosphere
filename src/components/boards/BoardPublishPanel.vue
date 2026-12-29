<script setup lang="ts">
import { computed, ref, watch } from 'vue'
import { BOARD_LIMITS, isValidSlug, publishRequirements, slugify } from '@/lib/boards'
import type { Board } from '@/lib/types'

const props = defineProps<{
  /** Null until the board is saved for the first time. */
  board: Pick<Board, 'status' | 'slug'> | null
  title: string
  intro: string
  items: { note: string }[]
  canPublish: boolean
  busy: boolean
}>()
const emit = defineEmits<{ publish: [slug: string]; unpublish: [] }>()

const requirements = computed(() => publishRequirements(props.intro, props.items))
const complete = computed(() => props.title.trim() !== '' && requirements.value.every((r) => r.met))

// The suggestion follows the title until the address is edited by hand.
const slug = ref('')
const edited = ref(false)
watch(() => props.title, (title) => { if (!edited.value) slug.value = slugify(title) }, { immediate: true })
const address = computed(() => props.board?.slug ?? slug.value)
const slugOk = computed(() => isValidSlug(address.value))
</script>

<template>
  <section class="rounded-lg border border-bg-tertiary p-5" aria-labelledby="publish-heading">
    <h2 id="publish-heading" class="text-lg font-semibold">
      {{ board?.status === 'published' ? 'This board is public' : 'Publish' }}
    </h2>

    <template v-if="board?.status === 'published'">
      <p class="mt-1 text-sm text-text-secondary">Everyone who is signed in can read it here, and the public website may show it to everybody. Saved changes are visible right away.</p>
      <button type="button" :disabled="busy" class="mt-4 rounded bg-bg-tertiary px-4 py-2 text-sm font-medium hover:bg-bg-hover disabled:opacity-50" @click="emit('unpublish')">
        Make private again
      </button>
    </template>

    <p v-else-if="board?.status === 'hidden'" class="mt-1 text-sm text-text-secondary">
      A moderator has hidden this board. You can still change it, but only a moderator can make it public again.
    </p>

    <p v-else-if="!canPublish" class="mt-1 text-sm text-text-secondary">
      Only you can see this board. Publishing needs the "Publish Boards" permission in the community's home space.
    </p>

    <template v-else>
      <p class="mt-1 text-sm text-text-secondary">Everyone who is signed in will be able to read it here, and the public website may show it to everybody. It needs:</p>
      <ul class="mt-3 space-y-1 text-sm">
        <li v-for="r in requirements" :key="r.label" class="flex items-center gap-2" :class="r.met ? 'text-text-primary' : 'text-text-secondary'">
          <span class="w-4 text-center" :class="r.met ? 'text-success' : ''" aria-hidden="true">{{ r.met ? '✓' : '○' }}</span>
          {{ r.label }}
          <span class="sr-only">{{ r.met ? '(done)' : '(missing)' }}</span>
        </li>
      </ul>
      <div class="mt-4">
        <label for="board-slug" class="mb-1 block text-sm font-medium text-text-secondary">Address</label>
        <div class="flex items-center overflow-hidden rounded border border-bg-tertiary bg-bg-primary focus-within:border-accent">
          <span class="flex-shrink-0 pl-3 text-sm text-text-secondary">/boards/</span>
          <input
            id="board-slug" :value="address" type="text" :readonly="!!board?.slug" :maxlength="BOARD_LIMITS.slugMax" spellcheck="false" autocapitalize="off"
            class="min-w-0 flex-1 bg-transparent py-2 pr-3 text-sm text-text-primary outline-none read-only:text-text-secondary"
            aria-describedby="board-slug-hint"
            @input="edited = true; slug = ($event.target as HTMLInputElement).value.trim().toLowerCase()"
          />
        </div>
        <p id="board-slug-hint" class="mt-1 text-xs" :class="address && !slugOk ? 'text-danger' : 'text-text-secondary'">
          <template v-if="board?.slug">A board keeps its first address, so that links to it keep working.</template>
          <template v-else>Small letters, digits and hyphens, at least three characters. It can't be changed later.</template>
        </p>
      </div>
      <button
        type="button" :disabled="busy || !complete || !slugOk"
        class="mt-4 rounded bg-accent px-4 py-2 text-sm font-medium text-white hover:bg-accent-hover disabled:opacity-50"
        @click="emit('publish', address)"
      >
        Save and publish
      </button>
    </template>
  </section>
</template>
