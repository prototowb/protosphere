<script setup lang="ts">
import { computed } from 'vue'
import { getEmojiUrl } from '@/lib/emojiMap'
import EmojiIcon from '@/components/ui/EmojiIcon.vue'

const props = defineProps<{ text: string; size?: string }>()

type Segment = { type: 'text' | 'link' | 'emoji'; value: string }

// Matches extended pictographic emoji (covers most standard emoji + ZWJ sequences),
// regional indicator flag pairs, and keycap sequences.
// getEmojiUrl() validates each match has a Twemoji SVG — unrecognised sequences fall back to text.
const EMOJI_RE =
  /\p{Extended_Pictographic}(\u200D\p{Extended_Pictographic})*\uFE0F?|[\u{1F1E0}-\u{1F1FF}]{2}|[0-9#*]\uFE0F\u20E3/gu

/** Plain web addresses become links; closing punctuation stays outside. */
function splitLinks(text: string): Segment[] {
  return text
    .split(/(https?:\/\/[^\s<>"]*[^\s<>"'.,;:!?)\]])/)
    .map((value, i): Segment => ({ type: i % 2 ? 'link' : 'text', value }))
    .filter((seg) => seg.value)
}

const segments = computed<Segment[]>(() => {
  const text = props.text ?? ''
  const result: Segment[] = []
  let lastIndex = 0

  // eslint-disable-next-line vue/no-side-effects-in-computed-properties -- stateful regex must be reset before each use
  EMOJI_RE.lastIndex = 0
  let match: RegExpExecArray | null

  while ((match = EMOJI_RE.exec(text)) !== null) {
    if (!getEmojiUrl(match[0])) continue // not a recognised Twemoji — let it fall through as text

    if (match.index > lastIndex) {
      result.push(...splitLinks(text.slice(lastIndex, match.index)))
    }
    result.push({ type: 'emoji', value: match[0] })
    lastIndex = match.index + match[0].length
  }

  if (lastIndex < text.length) {
    result.push(...splitLinks(text.slice(lastIndex)))
  }

  return result
})
</script>

<template>
  <span>
    <template v-for="(seg, i) in segments" :key="i">
      <EmojiIcon v-if="seg.type === 'emoji'" :emoji="seg.value" :size="size ?? '1.1em'" />
      <a v-else-if="seg.type === 'link'" :href="seg.value" target="_blank" rel="noopener noreferrer" class="break-all text-accent hover:underline" @click.stop>{{ seg.value }}</a>
      <span v-else>{{ seg.value }}</span>
    </template>
  </span>
</template>
