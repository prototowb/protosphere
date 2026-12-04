/**
 * Sign in to apps with Protosphere: Supabase calls behind the consent page
 * and the "Connected apps" list in Settings (PTSPH-213).
 *
 * Only available with the Supabase backend; in local-only mode `supabase`
 * is null and these return empty / not-trusted results.
 */
import { supabase } from '@/lib/supabase'
import { NOT_TRUSTED, parseClientTrust, type ClientTrust } from '@/lib/oauthConsent'

/** Trust for an OAuth client on this instance. Any failure means not trusted. */
export async function fetchClientTrust(clientId: string): Promise<ClientTrust> {
  if (!supabase || !clientId) return { ...NOT_TRUSTED }
  try {
    const { data, error } = await supabase.rpc('get_oauth_client_trust', { p_client_id: clientId })
    if (error) return { ...NOT_TRUSTED }
    return parseClientTrust(data)
  } catch {
    return { ...NOT_TRUSTED }
  }
}

export interface ConnectedApp {
  clientId: string
  /** Integration name when linked on this instance, else the registered client name. */
  name: string
  /**
   * Trusted on this instance: the consent page approves it again without
   * asking, so revoking only ends the current grant.
   */
  trusted: boolean
  scopes: string[]
  grantedAt: string
}

/** Apps the signed-in user has allowed to sign in with Protosphere. */
export async function listConnectedApps(): Promise<ConnectedApp[]> {
  if (!supabase) return []
  const { data, error } = await supabase.auth.oauth.listGrants()
  if (error) throw error
  const grants = data ?? []
  return Promise.all(
    grants.map(async (g) => {
      const trust = await fetchClientTrust(g.client.id)
      return {
        clientId: g.client.id,
        name: trust.name ?? (g.client.name?.trim() || 'Unnamed app'),
        trusted: trust.trusted,
        scopes: g.scopes ?? [],
        grantedAt: g.granted_at,
      }
    }),
  )
}

/** Stop an app signing in with Protosphere. The app keeps its own account and data. */
export async function revokeConnectedApp(clientId: string): Promise<void> {
  if (!supabase) return
  const { error } = await supabase.auth.oauth.revokeGrant({ clientId })
  if (error) throw error
}
