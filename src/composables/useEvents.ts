import { ref } from 'vue'
import { backend } from '@/lib/backend'
import { useAuthStore } from '@/stores/auth'
import type { AppEvent, EventRsvp, RsvpStatus } from '@/lib/types'

export function useEvents() {
  const authStore = useAuthStore()
  const events = ref<AppEvent[]>([])
  const rsvpsByEvent = ref<Record<string, EventRsvp[]>>({})
  const loading = ref(false)

  async function fetchEvents(serverId: string) {
    loading.value = true
    try {
      const list = await backend.events.list(serverId)
      const rsvps: Record<string, EventRsvp[]> = Object.fromEntries(list.map((e) => [e.id, []]))
      for (const r of await backend.events.getRsvps(list.map((e) => e.id))) rsvps[r.event_id]?.push(r)
      rsvpsByEvent.value = rsvps
      events.value = list
    } finally {
      loading.value = false
    }
  }

  async function createEvent(data: Parameters<typeof backend.events.create>[0]) {
    const event = await backend.events.create(data)
    events.value.push(event)
    return event
  }

  async function rsvp(eventId: string, userId: string, status: RsvpStatus) {
    const result = await backend.events.rsvp(eventId, userId, status)
    const list = rsvpsByEvent.value[eventId] ?? []
    const idx = list.findIndex((r) => r.user_id === userId)
    if (idx !== -1) list[idx] = result
    else list.push(result)
    rsvpsByEvent.value[eventId] = list
  }

  async function deleteEvent(event: AppEvent) {
    await backend.events.delete(event.id)
    events.value = events.value.filter((e) => e.id !== event.id)
    if (authStore.user?.id) {
      backend.audit_log.log(event.server_id, authStore.user.id, 'event.delete', 'event', event.id, { name: event.title }).catch(() => {})
    }
  }

  return { events, rsvpsByEvent, loading, fetchEvents, createEvent, rsvp, deleteEvent }
}
