import { describe, it, expect, vi, beforeEach } from 'vitest'

const { rpc, listGrants, revokeGrant } = vi.hoisted(() => ({
  rpc: vi.fn(),
  listGrants: vi.fn(),
  revokeGrant: vi.fn(),
}))

vi.mock('@/lib/supabase', () => ({
  supabase: { rpc, auth: { oauth: { listGrants, revokeGrant } } },
}))

import { fetchClientTrust, listConnectedApps, revokeConnectedApp } from '@/lib/oauthApps'

beforeEach(() => {
  rpc.mockReset()
  listGrants.mockReset()
  revokeGrant.mockReset()
})

describe('fetchClientTrust', () => {
  it('asks the trust lookup for the client', async () => {
    rpc.mockResolvedValue({ data: [{ trusted: true, name: 'Learn' }], error: null })
    await expect(fetchClientTrust('c1')).resolves.toEqual({ trusted: true, name: 'Learn' })
    expect(rpc).toHaveBeenCalledWith('get_oauth_client_trust', { p_client_id: 'c1' })
  })
  it('is not trusted when the lookup fails or throws', async () => {
    rpc.mockResolvedValueOnce({ data: null, error: { message: 'boom' } })
    await expect(fetchClientTrust('c1')).resolves.toEqual({ trusted: false, name: null })
    rpc.mockRejectedValueOnce(new Error('network'))
    await expect(fetchClientTrust('c1')).resolves.toEqual({ trusted: false, name: null })
  })
  it('does not call out without a client id', async () => {
    await expect(fetchClientTrust('')).resolves.toEqual({ trusted: false, name: null })
    expect(rpc).not.toHaveBeenCalled()
  })
})

describe('listConnectedApps', () => {
  it('names grants after the linked integration, else the registered client', async () => {
    listGrants.mockResolvedValue({
      data: [
        { client: { id: 'c1', name: 'learn-prod-client' }, scopes: ['openid', 'email'], granted_at: '2026-12-01T00:00:00Z' },
        { client: { id: 'c2', name: 'Other App' }, scopes: ['openid'], granted_at: '2026-12-02T00:00:00Z' },
      ],
      error: null,
    })
    rpc.mockImplementation(async (_fn: string, { p_client_id }: { p_client_id: string }) => ({
      data: p_client_id === 'c1' ? [{ trusted: true, name: 'Protocode Learn' }] : [{ trusted: false, name: null }],
      error: null,
    }))
    await expect(listConnectedApps()).resolves.toEqual([
      { clientId: 'c1', name: 'Protocode Learn', trusted: true, scopes: ['openid', 'email'], grantedAt: '2026-12-01T00:00:00Z' },
      { clientId: 'c2', name: 'Other App', trusted: false, scopes: ['openid'], grantedAt: '2026-12-02T00:00:00Z' },
    ])
  })
  it('throws when the grants cannot be listed', async () => {
    listGrants.mockResolvedValue({ data: null, error: new Error('nope') })
    await expect(listConnectedApps()).rejects.toThrow('nope')
  })
})

describe('revokeConnectedApp', () => {
  it('revokes the grant for the client', async () => {
    revokeGrant.mockResolvedValue({ data: {}, error: null })
    await revokeConnectedApp('c1')
    expect(revokeGrant).toHaveBeenCalledWith({ clientId: 'c1' })
  })
  it('throws on failure', async () => {
    revokeGrant.mockResolvedValue({ data: null, error: new Error('denied') })
    await expect(revokeConnectedApp('c1')).rejects.toThrow('denied')
  })
})
