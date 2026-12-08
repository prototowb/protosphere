import { describe, it, expect } from 'vitest'
import {
  appOrigin,
  classifyConsentError,
  consentAppName,
  decideConsent,
  describeScopes,
  NOT_TRUSTED,
  parseClientTrust,
  withChatSessionId,
  type ConsentDetails,
} from '@/lib/oauthConsent'

const CLIENT = '51e24937-d159-493d-b387-bb1d5b5d2099'

const details = (clientId = CLIENT): ConsentDetails => ({
  authorization_id: 'abc',
  redirect_uri: 'https://app.example.test/auth/protosphere/callback',
  client: { id: clientId, name: 'Registered Name', uri: '', logo_uri: '' },
  user: { id: 'u1', email: 'someone@example.test' },
  scope: 'openid email',
})

describe('parseClientTrust', () => {
  it('reads the single row the trust lookup returns', () => {
    expect(parseClientTrust([{ trusted: true, name: 'Learn' }])).toEqual({ trusted: true, name: 'Learn' })
    expect(parseClientTrust([{ trusted: false, name: null }])).toEqual({ trusted: false, name: null })
  })
  it('accepts a bare row object', () => {
    expect(parseClientTrust({ trusted: true, name: 'Learn' })).toEqual({ trusted: true, name: 'Learn' })
  })
  it('is not trusted for anything unexpected', () => {
    for (const raw of [null, undefined, [], [{}], [{ trusted: 'yes', name: 'x' }], 'true', [{ trusted: 1 }]]) {
      expect(parseClientTrust(raw)).toEqual(NOT_TRUSTED)
    }
  })
  it('drops a non-string or blank name', () => {
    expect(parseClientTrust([{ trusted: true, name: 42 }])).toEqual({ trusted: true, name: null })
    expect(parseClientTrust([{ trusted: false, name: '  ' }])).toEqual({ trusted: false, name: null })
  })
})

describe('decideConsent', () => {
  it('follows redirect_url when consent was already given', () => {
    expect(decideConsent({ redirect_url: 'https://x.test/cb?code=1' }, NOT_TRUSTED)).toEqual({
      kind: 'redirect',
      url: 'https://x.test/cb?code=1',
    })
  })
  it('approves a trusted client without a prompt', () => {
    expect(decideConsent(details(), { trusted: true, name: 'Learn' })).toEqual({ kind: 'approve', authorizationId: 'abc' })
  })
  it('asks for a linked but untrusted client, named after its integration', () => {
    const d = details()
    expect(decideConsent(d, { trusted: false, name: 'Learn' })).toEqual({ kind: 'prompt', details: d, appName: 'Learn' })
  })
  it('asks for an unknown client, named as registered', () => {
    const d = details('someone-else')
    expect(decideConsent(d, NOT_TRUSTED)).toEqual({ kind: 'prompt', details: d, appName: 'Registered Name' })
  })
})

describe('consentAppName', () => {
  it('prefers the integration name, then the registered client name', () => {
    expect(consentAppName(details(), { trusted: false, name: 'Learn' })).toBe('Learn')
    expect(consentAppName(details(), NOT_TRUSTED)).toBe('Registered Name')
  })
  it('falls back to the redirect host, then a generic label', () => {
    const d = details()
    d.client.name = ''
    expect(consentAppName(d, NOT_TRUSTED)).toBe('app.example.test')
    d.redirect_uri = 'not a url'
    expect(consentAppName(d, NOT_TRUSTED)).toBe('This app')
  })
})

describe('describeScopes', () => {
  it('describes known scopes in order, once each', () => {
    expect(describeScopes('openid email email')).toEqual(['Confirm who you are', 'Your email address'])
  })
  it('describes profile and phone', () => {
    expect(describeScopes('profile phone')).toEqual(['Confirm who you are', 'Your name and profile picture', 'Your phone number'])
  })
  it('lists unknown scopes as they are', () => {
    expect(describeScopes(' openid  custom:read ')).toEqual(['Confirm who you are', 'custom:read'])
  })
  it('always confirms identity, even for an empty scope', () => {
    expect(describeScopes('')).toEqual(['Confirm who you are'])
  })
})

describe('classifyConsentError', () => {
  it('treats a missing authorization as expired', () => {
    expect(classifyConsentError({ code: 'oauth_authorization_not_found', status: 404 })).toBe('expired')
    expect(classifyConsentError({ status: 404 })).toBe('expired')
  })
  it('treats anything else as a failure', () => {
    expect(classifyConsentError({ code: 'unexpected_failure', status: 500 })).toBe('failed')
    expect(classifyConsentError(null)).toBe('failed')
  })
})

describe('appOrigin', () => {
  it('is the origin of an http(s) redirect URI', () => {
    expect(appOrigin('https://app.example.test/auth/protosphere/callback')).toBe('https://app.example.test')
    expect(appOrigin('http://localhost:5174/cb')).toBe('http://localhost:5174')
  })
  it('is null for anything else', () => {
    expect(appOrigin('javascript:alert(1)')).toBeNull()
    expect(appOrigin('not a url')).toBeNull()
    expect(appOrigin(undefined)).toBeNull()
  })
})

describe('withChatSessionId', () => {
  it('adds chat_sid and keeps code and state', () => {
    const out = new URL(withChatSessionId('https://l.test/cb?code=c1&state=s1', 'sid-1'))
    expect(out.searchParams.get('code')).toBe('c1')
    expect(out.searchParams.get('state')).toBe('s1')
    expect(out.searchParams.get('chat_sid')).toBe('sid-1')
  })
  it('adds chat_sid to a denial too', () => {
    const out = new URL(withChatSessionId('https://l.test/cb?error=access_denied&state=s1', 'sid-1'))
    expect(out.searchParams.get('error')).toBe('access_denied')
    expect(out.searchParams.get('chat_sid')).toBe('sid-1')
  })
  it('leaves the URL alone without a sid', () => {
    expect(withChatSessionId('https://l.test/cb?code=c1', null)).toBe('https://l.test/cb?code=c1')
  })
  it('leaves an unparsable URL alone', () => {
    expect(withChatSessionId('not a url', 'sid-1')).toBe('not a url')
  })
})
