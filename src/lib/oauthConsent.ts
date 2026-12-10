/**
 * Sign in to apps with Protosphere: consent decisions (PTSPH-213).
 *
 * Supabase Auth's OAuth 2.1 server sends the browser to
 * `/oauth/consent?authorization_id=…` (Site URL + `[auth.oauth_server]
 * authorization_url_path`). OAuthConsentPage reads the request with
 * `supabase.auth.oauth.getAuthorizationDetails`, then:
 *   - consent already stored: Auth returns only `redirect_url`; follow it;
 *   - the instance admin marked the app as trusted (integrations.oauth_trusted
 *     on an enabled integration, read through get_oauth_client_trust):
 *     approve with no prompt, so a signed-in user goes straight back;
 *   - any other app: show a prompt.
 *
 * The redirect back also carries `chat_sid`, this browser's Protosphere
 * session id, so a same-site app can take part in single sign-out
 * (see singleSignOut.ts).
 */
import type { OAuthAuthorizationDetails, OAuthRedirect } from '@supabase/supabase-js'

export type ConsentDetails = OAuthAuthorizationDetails

/** What this instance says about an OAuth client. */
export interface ClientTrust {
  /** Approve without a prompt. */
  trusted: boolean
  /** Name of the linked, enabled integration, if any. */
  name: string | null
}

export const NOT_TRUSTED: Readonly<ClientTrust> = Object.freeze({ trusted: false, name: null })

export type ConsentStep =
  | { kind: 'redirect'; url: string }
  | { kind: 'approve'; authorizationId: string }
  | { kind: 'prompt'; details: ConsentDetails; appName: string }

/** Normalise the get_oauth_client_trust() result. Anything unexpected is not trusted. */
export function parseClientTrust(data: unknown): ClientTrust {
  const row: unknown = Array.isArray(data) ? data[0] : data
  if (!row || typeof row !== 'object') return { ...NOT_TRUSTED }
  const { trusted, name } = row as { trusted?: unknown; name?: unknown }
  if (typeof trusted !== 'boolean') return { ...NOT_TRUSTED }
  return { trusted, name: typeof name === 'string' && name.trim() !== '' ? name : null }
}

/** The name to show for the app asking to sign the user in. */
export function consentAppName(details: ConsentDetails, trust: ClientTrust): string {
  if (trust.name) return trust.name
  if (details.client?.name?.trim()) return details.client.name
  try {
    return new URL(details.redirect_uri).hostname || 'This app'
  } catch {
    return 'This app'
  }
}

export function decideConsent(data: ConsentDetails | OAuthRedirect, trust: ClientTrust): ConsentStep {
  if (!('authorization_id' in data)) return { kind: 'redirect', url: data.redirect_url }
  if (trust.trusted) return { kind: 'approve', authorizationId: data.authorization_id }
  return { kind: 'prompt', details: data, appName: consentAppName(data, trust) }
}

const IDENTITY_LABEL = 'Confirm who you are'

const SCOPE_LABELS: Record<string, string> = {
  openid: IDENTITY_LABEL,
  email: 'Your email address',
  profile: 'Your name and profile picture',
  phone: 'Your phone number',
}

/** Human-readable lines for a space-separated scope string. */
export function describeScopes(scope: string): string[] {
  const seen = new Set<string>()
  const lines = [IDENTITY_LABEL]
  for (const s of scope.split(/\s+/).filter(Boolean)) {
    if (seen.has(s) || s === 'openid') continue
    seen.add(s)
    lines.push(SCOPE_LABELS[s] ?? s)
  }
  return lines
}

/**
 * A request Auth no longer knows (expired after 10 minutes, already used, or
 * never existed) comes back as 404 `oauth_authorization_not_found`.
 */
export function classifyConsentError(err: { code?: string; status?: number } | null | undefined): 'expired' | 'failed' {
  if (!err) return 'failed'
  if (err.code === 'oauth_authorization_not_found' || err.status === 404) return 'expired'
  return 'failed'
}

/** Origin of an http(s) redirect URI, for a "back to the app" link. */
export function appOrigin(redirectUri: string | null | undefined): string | null {
  if (!redirectUri) return null
  try {
    const url = new URL(redirectUri)
    return url.protocol === 'https:' || url.protocol === 'http:' ? url.origin : null
  } catch {
    return null
  }
}

export function withChatSessionId(redirectUrl: string, sid: string | null): string {
  if (!sid) return redirectUrl
  try {
    const url = new URL(redirectUrl)
    url.searchParams.set('chat_sid', sid)
    return url.href
  } catch {
    return redirectUrl
  }
}
