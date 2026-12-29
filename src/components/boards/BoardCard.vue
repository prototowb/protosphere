<script setup lang="ts">
import { boardPath } from '@/lib/boards'
import { formatDate } from '@/lib/formatters'
import UserAvatar from '@/components/user/UserAvatar.vue'
import BoardStatusBadge from '@/components/boards/BoardStatusBadge.vue'
import type { BoardSummary } from '@/lib/types'

defineProps<{
  board: BoardSummary
  /** Show the status and the last change instead of the curator. */
  own?: boolean
}>()
</script>

<template>
  <router-link
    :to="boardPath(board)"
    class="block rounded-lg bg-bg-secondary p-5 transition-colors hover:bg-bg-hover focus-visible:outline-2 focus-visible:outline-accent"
  >
    <div class="flex items-start justify-between gap-3">
      <h2 class="min-w-0 break-words text-lg font-semibold">{{ board.title }}</h2>
      <BoardStatusBadge v-if="own" :status="board.status" />
    </div>
    <p v-if="board.intro" class="mt-1 line-clamp-2 break-words text-sm text-text-secondary">{{ board.intro }}</p>
    <div class="mt-3 flex flex-wrap items-center gap-x-2 gap-y-1 text-xs text-text-secondary">
      <template v-if="!own">
        <UserAvatar :src="board.owner.avatar_url" :alt="board.owner.display_name" size="xs" />
        <span class="font-medium">{{ board.owner.display_name }}</span>
        <span aria-hidden="true">·</span>
      </template>
      <span>{{ board.item_count }} {{ board.item_count === 1 ? 'source' : 'sources' }}</span>
      <span aria-hidden="true">·</span>
      <span v-if="own">Last change: {{ formatDate(board.updated_at) }}</span>
      <span v-else-if="board.published_at">{{ formatDate(board.published_at) }}</span>
    </div>
  </router-link>
</template>
