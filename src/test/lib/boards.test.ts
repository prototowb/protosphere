import { describe, it, expect } from 'vitest'
import {
  boardErrorMessage, boardPath, draftsToItems, groupBySection, hostOf, isBlankItem, isUuid, isValidSlug, itemProblems,
  itemsToDrafts, moveItem, normalizeBoardUrl, publishRequirements, slugify, type BoardItemDraft,
} from '@/lib/boards'

const draft = (over: Partial<BoardItemDraft> = {}): BoardItemDraft => ({
  id: 'i1', url: 'https://example.org/a', title: 'A', note: 'why', section: '', ...over,
})

describe('normalizeBoardUrl', () => {
  it.each([
    ['https://example.org', 'https://example.org/'],
    ['  example.org/a?b=c#d ', 'https://example.org/a?b=c#d'],
    ['localhost.example:8443/x', 'https://localhost.example:8443/x'],
    ['HTTPS://Example.org/A', 'https://example.org/A'],
    ['https://example.org/a b"c', 'https://example.org/a%20b%22c'],
    ['https://de.wikipedia.org/wiki/Müller_(Beruf)', 'https://de.wikipedia.org/wiki/M%C3%BCller_(Beruf)'],
    ['https://bücher.example/', 'https://xn--bcher-kva.example/'],
    ['https://learn.protocode.xyz/lesson/1/2/3?course=python', 'https://learn.protocode.xyz/lesson/1/2/3?course=python'],
  ])('accepts %s', (input, stored) => {
    expect(normalizeBoardUrl(input)).toBe(stored)
  })

  it.each([
    '', '   ', 'word', 'http://example.org', 'javascript:alert(1)', 'data:text/html,x', 'ftp://example.org', 'mailto:a@example.org',
    'https://', 'https://user@example.org', 'https://user:pw@example.org', 'https://chat.example.org@evil.example', 'https://[::1]/',
    'https://example.org/`x`' + 'x'.repeat(2048),
  ])('refuses %s', (input) => {
    expect(normalizeBoardUrl(input)).toBeNull()
  })
})

describe('slugify and isValidSlug', () => {
  it.each([
    ['Getting started with Rust', 'getting-started-with-rust'],
    ['Größe & Maß: Übung', 'groesse-mass-uebung'],
    ['  --Café!  ', 'cafe'],
    ['日本', ''],
    ['New', ''],
  ])('%s → %s', (title, slug) => {
    expect(slugify(title)).toBe(slug)
  })

  it('never suggests an invalid address', () => {
    const slug = slugify(`${'a'.repeat(79)} b`)
    expect(slug).toBe('a'.repeat(79))
    expect(isValidSlug(slug)).toBe(true)
  })

  it.each(['ab', 'Abc', 'a--b', '-abc', 'abc-', 'a b', 'new', 'a'.repeat(81)])('refuses %s', (slug) => {
    expect(isValidSlug(slug)).toBe(false)
  })
})

describe('sections and order', () => {
  it('groups by section in the order of the first item', () => {
    const items = [{ n: 1, section: null }, { n: 2, section: 'B' }, { n: 3, section: ' ' }, { n: 4, section: 'A' }, { n: 5, section: 'B' }]
    expect(groupBySection(items).map((g) => [g.section, g.items.map((i) => i.n)])).toEqual([[null, [1, 3]], ['B', [2, 5]], ['A', [4]]])
  })

  it('moves an item and ignores impossible moves', () => {
    expect(moveItem(['a', 'b', 'c'], 0, 2)).toEqual(['b', 'c', 'a'])
    expect(moveItem(['a', 'b'], 0, -1)).toEqual(['a', 'b'])
    expect(moveItem(['a', 'b'], 1, 2)).toEqual(['a', 'b'])
  })
})

describe('items', () => {
  it('names what is missing', () => {
    expect(itemProblems(draft())).toEqual({})
    expect(Object.keys(itemProblems(draft({ url: '', title: ' ' })))).toEqual(['url', 'title'])
    expect(itemProblems(draft({ url: 'http://example.org' })).url).toContain('https://')
  })

  it('knows an untouched item, even with a section filled in for it', () => {
    expect(isBlankItem(draft({ url: ' ', title: '', note: '', section: 'Start' }))).toBe(true)
    expect(isBlankItem(draft({ url: '', title: '', note: 'x' }))).toBe(false)
  })

  it('stores trimmed rows numbered in order, and reads them back', () => {
    const rows = draftsToItems([draft({ url: 'example.org', title: ' A ', section: ' S ' }), draft({ id: 'i2', section: ' ' })])
    expect(rows).toEqual([
      { id: 'i1', url: 'https://example.org/', title: 'A', note: 'why', section: 'S', position: 0 },
      { id: 'i2', url: 'https://example.org/a', title: 'A', note: 'why', section: null, position: 1 },
    ])
    expect(itemsToDrafts(rows.map((r) => ({ ...r, board_id: 'b', created_at: '' })))[1]).toEqual(draft({ id: 'i2' }))
  })
})

describe('publishRequirements', () => {
  const met = (intro: string, notes: string[]) => publishRequirements(intro, notes.map((note) => ({ note }))).map((r) => r.met)
  it('needs an introduction, three sources and a note on each', () => {
    expect(met('', [])).toEqual([false, false, false])
    expect(met('x', ['a', 'b'])).toEqual([true, false, true])
    expect(met(' ', ['a', 'b', ' '])).toEqual([false, true, false])
    expect(met('x', ['a', 'b', 'c'])).toEqual([true, true, true])
  })
})

describe('small helpers', () => {
  it('shows the host without www', () => {
    expect(hostOf('https://www.example.org/a')).toBe('example.org')
    expect(hostOf('nonsense')).toBe('')
  })
  it('uses the address once there is one', () => {
    expect(boardPath({ id: 'x', slug: null })).toBe('/boards/x')
    expect(boardPath({ id: 'x', slug: 'abc' })).toBe('/boards/abc')
  })
  it('tells ids from addresses', () => {
    expect(isUuid('6f1c1a52-3d1c-4a55-9d2f-0e6f7c1b2a3d')).toBe(true)
    expect(isUuid('getting-started')).toBe(false)
  })
  it('explains refusals', () => {
    expect(boardErrorMessage({ code: '23505' }, 'x')).toContain('taken')
    expect(boardErrorMessage({ code: '23514', message: 'a published board needs at least three sources' }, 'x')).toContain('three sources')
    expect(boardErrorMessage({ code: 'P0002' }, 'x')).toContain('not available')
    expect(boardErrorMessage(new TypeError('Failed to fetch'), 'fallback')).toBe('fallback')
    expect(boardErrorMessage(null, 'fallback')).toBe('fallback')
  })
})
