import { describe, it, expect } from 'vitest'
import { mount } from '@vue/test-utils'
import RichText from '@/components/ui/RichText.vue'

const links = (text: string) => mount(RichText, { props: { text } }).findAll('a').map((a) => a.attributes('href'))

describe('RichText links', () => {
  it('links web addresses and leaves closing punctuation outside', () => {
    expect(links('See https://example.org/a?b=1, or (http://example.org/c).')).toEqual(['https://example.org/a?b=1', 'http://example.org/c'])
  })

  it('keeps the whole text', () => {
    const text = 'About this board: https://example.org/boards/x 👍 done.'
    const wrapper = mount(RichText, { props: { text } })
    expect(wrapper.text().replace(/\s+/g, ' ')).toContain('About this board: https://example.org/boards/x')
    expect(wrapper.text()).toContain('done.')
  })

  it('makes no link of anything else, and never renders markup', () => {
    const wrapper = mount(RichText, { props: { text: 'javascript:alert(1) <a href="https://example.org">x</a> https://' } })
    expect(wrapper.findAll('a').map((a) => a.attributes('href'))).toEqual(['https://example.org'])
    expect(wrapper.text()).toContain('<a href="')
  })
})
