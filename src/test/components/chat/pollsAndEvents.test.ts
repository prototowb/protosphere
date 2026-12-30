import { describe, it, expect } from 'vitest'
import { mount } from '@vue/test-utils'
import PollCard from '@/components/chat/PollCard.vue'
import EventsPanel from '@/components/community/EventsPanel.vue'
import type { AppEvent, PollWithResults } from '@/lib/types'

describe('PollCard', () => {
  const card = (closed_at: string | null, canManage: boolean) => mount(PollCard, {
    props: {
      pollResult: { poll: { id: 'p', question: 'Tea?', closed_at }, options: [{ id: 'yes', text: 'yes', vote_count: 1 }], myVote: 'yes', total_votes: 1 } as unknown as PollWithResults,
      userId: 'me',
      canManage,
    },
  })

  it('offers closing and deleting to those who may', async () => {
    expect(card(null, false).text()).not.toMatch(/Close poll|Delete poll/)
    const open = card(null, true)
    expect(open.text()).toMatch(/Close poll.*Delete poll/)
    await open.findAll('button').find((b) => b.text() === 'Delete poll')!.trigger('click')
    expect(open.emitted('delete')).toHaveLength(1)
  })

  it('a closed poll can only be deleted', () => {
    expect(card('2026-01-01', true).text()).not.toContain('Close poll')
    expect(card('2026-01-01', true).text()).toContain('Delete poll')
  })
})

describe('EventsPanel', () => {
  const events = ['me', 'other'].map((created_by) => ({ id: created_by, title: `by ${created_by}`, created_by, start_at: '2027-01-01T00:00:00Z' })) as AppEvent[]
  const deletable = (canModerate: boolean) => {
    const panel = mount(EventsPanel, { props: { events, rsvpsByEvent: {}, userId: 'me', serverId: 's', channels: [], canModerate } })
    return panel.findAll('.rounded-lg').filter((e) => e.text().includes('Delete event')).map((e) => e.find('p').text())
  }

  it('moderators delete every event, everybody else their own', () => {
    expect(deletable(true)).toEqual(['by me', 'by other'])
    expect(deletable(false)).toEqual(['by me'])
  })
})
