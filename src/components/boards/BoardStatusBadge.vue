<script setup lang="ts">
import type { BoardStatus } from '@/lib/types'

defineProps<{ status: BoardStatus }>()

const LABELS: Record<BoardStatus, string> = { private: 'Private', published: 'Published', hidden: 'Hidden by a moderator' }
const STYLES: Record<BoardStatus, string> = {
  private: 'bg-bg-tertiary text-text-secondary',
  published: 'bg-success/15 text-success',
  hidden: 'bg-danger/15 text-danger',
}
</script>

<template>
  <span class="inline-block flex-shrink-0 rounded px-2 py-0.5 text-xs font-medium" :class="STYLES[status]">{{ LABELS[status] }}</span>
</template>
