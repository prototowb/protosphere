import { describe, it, expect } from 'vitest'
import { signInMethodsFromSettings } from '@/lib/signInMethods'

const settings = (over = {}) => ({
  external: { github: true, google: false, email: true },
  disable_signup: false,
  mailer_autoconfirm: false,
  ...over,
})

describe('signInMethodsFromSettings', () => {
  it('shows the providers that are switched on', () => {
    expect(signInMethodsFromSettings(settings(), false)).toMatchObject({ github: true, google: false })
    expect(signInMethodsFromSettings(settings({ external: { google: true } }), false)).toMatchObject({ github: false, google: true })
    expect(signInMethodsFromSettings({}, true)).toEqual({ github: false, google: false, emailSignUp: false })
  })

  it('offers email sign-up only if the confirmation mail arrives or none is needed', () => {
    const offered = (over: object, sendsMail: boolean) => signInMethodsFromSettings(settings(over), sendsMail).emailSignUp
    expect(offered({}, false)).toBe(false)
    expect(offered({}, true)).toBe(true)
    expect(offered({ mailer_autoconfirm: true }, false)).toBe(true)
    expect(offered({ disable_signup: true }, true)).toBe(false)
    expect(offered({ external: { github: true, email: false } }, true)).toBe(false)
  })
})
