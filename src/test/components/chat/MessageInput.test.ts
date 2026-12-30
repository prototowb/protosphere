import { describe, it, expect } from 'vitest'
import { mount } from '@vue/test-utils'
import MessageInput from '@/components/chat/MessageInput.vue'

describe('MessageInput', () => {
  it('is empty after sending and shows a text again that could not be sent', async () => {
    const input = mount(MessageInput, { props: { modelValue: 'hello' } })
    const editor = input.find('[role=textbox]')
    expect(editor.text()).toBe('hello')
    await input.setProps({ modelValue: '' })
    expect(editor.text()).toBe('')
    await input.setProps({ modelValue: 'hello' })
    expect(editor.text()).toBe('hello')
  })

  it('never replaces what somebody has written meanwhile', async () => {
    const input = mount(MessageInput, { props: { modelValue: '' } })
    const editor = input.find('[role=textbox]')
    editor.element.textContent = 'something else'
    await input.setProps({ modelValue: 'hello' })
    expect(editor.text()).toBe('something else')
  })
})
