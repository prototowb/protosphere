import { ref } from 'vue'
import { backend } from '@/lib/backend'
import { useAuthStore } from '@/stores/auth'
import type { Poll, PollWithResults } from '@/lib/types'

export function usePolls() {
  const authStore = useAuthStore()
  const polls = ref<PollWithResults[]>([])

  async function fetchPolls(channelId: string) {
    polls.value = await backend.polls.listByChannel(channelId, authStore.user?.id ?? '')
  }

  async function createPoll(channelId: string, question: string, options: string[], createdBy: string) {
    await backend.polls.create(channelId, question, options, createdBy)
    await fetchPolls(channelId)
  }

  async function vote(pollId: string, optionId: string, userId: string) {
    await backend.polls.vote(pollId, optionId, userId)
    const result = await backend.polls.getResults(pollId, userId)
    const idx = polls.value.findIndex((p) => p.poll.id === pollId)
    if (idx !== -1) polls.value[idx] = result
  }

  async function closePoll(pollId: string, channelId: string) {
    await backend.polls.close(pollId)
    await fetchPolls(channelId)
  }

  async function deletePoll(poll: Poll, serverId: string) {
    await backend.polls.delete(poll.id)
    polls.value = polls.value.filter((p) => p.poll.id !== poll.id)
    if (authStore.user?.id) {
      backend.audit_log.log(serverId, authStore.user.id, 'poll.delete', 'poll', poll.id, { name: poll.question }).catch(() => {})
    }
  }

  return { polls, fetchPolls, createPoll, vote, closePoll, deletePoll }
}
