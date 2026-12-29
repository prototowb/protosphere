// Boards: hand-picked collections of sources with a note on each
// (PTSPH-226, PROJECT_ARCHITECTURE.md § "Boards"). The database enforces the
// rules; the functions here tell people about them before they save.
import type { Board, BoardItem } from '@/lib/types'

export const BOARD_LIMITS = {
  title: 120,
  intro: 4000,
  itemTitle: 200,
  note: 2000,
  section: 100,
  url: 2048,
  slugMin: 3,
  slugMax: 80,
  minPublishedItems: 3,
  maxItems: 200,
} as const

/** The constraint board_items_url of migration 065. */
const URL_RULE = /^https:\/\/[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?([/?#][^\s\p{Cc}"<>\\`]*)?$/u
const SLUG_RULE = /^[a-z0-9]+(-[a-z0-9]+)*$/
const UUID_RULE = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i

/** What the editor works with. `section` is an empty string for none. */
export interface BoardItemDraft {
  id: string
  url: string
  title: string
  note: string
  section: string
}

export function isUuid(value: string): boolean {
  return UUID_RULE.test(value)
}

/**
 * The address as it is stored, or null if it can't be used. Adds a missing
 * `https://`; everything that isn't a plain https address is refused.
 */
export function normalizeBoardUrl(input: string): string | null {
  const text = input.trim()
  if (!text) return null
  const hasScheme = /^[a-z][a-z0-9+.-]*:(?!\d)/i.test(text)
  let url: URL
  try {
    url = new URL(hasScheme ? text : `https://${text}`)
  } catch {
    return null
  }
  if (url.protocol !== 'https:' || url.username || url.password) return null
  if (!hasScheme && !url.hostname.includes('.')) return null
  return url.href.length <= BOARD_LIMITS.url && URL_RULE.test(url.href) ? url.href : null
}

/** Host name for display, without a leading `www.`. */
export function hostOf(url: string): string {
  try {
    return new URL(url).hostname.replace(/^www\./, '')
  } catch {
    return ''
  }
}

/** Suggested address for a title; empty if nothing usable is left. */
export function slugify(title: string): string {
  const slug = title
    .replace(/ß/g, 'ss')
    .replace(/[äÄ]/g, 'ae')
    .replace(/[öÖ]/g, 'oe')
    .replace(/[üÜ]/g, 'ue')
    .normalize('NFKD')
    .replace(/\p{M}/gu, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .slice(0, BOARD_LIMITS.slugMax)
    .replace(/^-+|-+$/g, '')
  return isValidSlug(slug) ? slug : ''
}

/** `new` is taken by the page /boards/new. */
export function isValidSlug(slug: string): boolean {
  return slug !== 'new' && slug.length >= BOARD_LIMITS.slugMin && slug.length <= BOARD_LIMITS.slugMax && SLUG_RULE.test(slug)
}

/** Items grouped by section, sections in the order of their first item. */
export function groupBySection<T extends { section: string | null }>(items: T[]): { section: string | null; items: T[] }[] {
  const groups = new Map<string | null, T[]>()
  for (const item of items) {
    const key = item.section?.trim() || null
    const group = groups.get(key)
    if (group) group.push(item)
    else groups.set(key, [item])
  }
  return [...groups].map(([section, grouped]) => ({ section, items: grouped }))
}

export function moveItem<T>(items: T[], from: number, to: number): T[] {
  if (from < 0 || from >= items.length || to < 0 || to >= items.length) return items
  const next = [...items]
  next.splice(to, 0, next.splice(from, 1)[0]!)
  return next
}

/** An added source that nobody has filled in yet. It isn't saved. */
export function isBlankItem(item: BoardItemDraft): boolean {
  return !item.url.trim() && !item.title.trim() && !item.note.trim()
}

/** Problems that keep an item from being saved, by field. */
export function itemProblems(item: BoardItemDraft): { url?: string; title?: string } {
  const problems: { url?: string; title?: string } = {}
  if (!item.url.trim()) problems.url = 'Add a link'
  else if (!normalizeBoardUrl(item.url)) problems.url = 'Use a complete address that starts with https://'
  if (!item.title.trim()) problems.title = 'Add a title'
  return problems
}

export interface PublishRequirement {
  label: string
  met: boolean
}

/** What a published board needs, in the order it is shown. */
export function publishRequirements(intro: string, items: { note: string }[]): PublishRequirement[] {
  return [
    { label: 'An introduction', met: intro.trim() !== '' },
    { label: `At least ${BOARD_LIMITS.minPublishedItems} sources`, met: items.length >= BOARD_LIMITS.minPublishedItems },
    { label: 'A note on every source', met: items.length > 0 && items.every((i) => i.note.trim() !== '') },
  ]
}

export function itemsToDrafts(items: BoardItem[]): BoardItemDraft[] {
  return items.map(({ id, url, title, note, section }) => ({ id, url, title, note, section: section ?? '' }))
}

/** Rows to store, in the order shown. Call only when `itemProblems` is empty for each. */
export function draftsToItems(drafts: BoardItemDraft[]): Omit<BoardItem, 'board_id' | 'created_at'>[] {
  return drafts.map((d, position) => ({
    id: d.id,
    url: normalizeBoardUrl(d.url) ?? d.url,
    title: d.title.trim(),
    note: d.note.trim(),
    section: d.section.trim() || null,
    position,
  }))
}

/** Path of a board: its address once it has one, else its id. */
export function boardPath(board: Pick<Board, 'id' | 'slug'>): string {
  return `/boards/${board.slug ?? board.id}`
}

/** A sentence for a refused request. */
export function boardErrorMessage(error: unknown, fallback: string): string {
  const { code, message } = (error ?? {}) as { code?: string; message?: string }
  switch (code) {
    case '23505':
      return 'This address is already taken. Choose another one.'
    case '42501':
      return "You don't have the permission for this."
    case 'P0002':
    case 'PGRST116':
      return 'This board is not available, or you may not change it any more.'
    case '23514':
      if (message?.includes('three sources')) return 'A published board needs at least three sources.'
      if (message?.includes('note on every')) return 'A published board needs a note on every source.'
      if (message?.includes('200 sources')) return `A board holds at most ${BOARD_LIMITS.maxItems} sources.`
      return 'Something on this board is missing or too long.'
    default:
      return fallback
  }
}
