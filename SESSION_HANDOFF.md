# Session Handoff

> **Rolling document.** Replace contents each session — this is "what the next session needs to know," not a permanent log. For long-term project state, see `PROJECT_STATUS.md`.

**Updated**: 2026-12-21
**Last session focus**: release of PTSPH-217 (2026-12-17). Before that: PTSPH-216 (2026-12-16); PTSPH-213, 214 and 215 (2026-12-10).

---

## Start here

1. **Live since 2026-12-17:** PTSPH-217, the router guard waits for the initial auth state.
   - Protected routes wait until the stored session has loaded (public routes still pass at once). Signed out, a direct load goes to `/login?redirect=<path>` before the page mounts. Signed in, there's no login flash or error state while a token refresh runs. After 10 s (`AUTH_LOADING_TIMEOUT_MS` in `src/stores/auth.ts`) the visitor counts as signed out, and a late session still signs them in. While waiting, the screen is blank; a splash would be a separate UX ticket.
   - **Behaviour change:** a signed-out direct load of an unknown path or of `/invite/:code` now goes to `/login?redirect=`. `/404` itself still renders.
   - **Path to `main`:** #53 into `development` (`87c7f63`), then release #54 to `main` (`a6465b9`). Staging check before the release: 24/24.
   - **Build:** `dist-main` `4a27418` (bundle `index-DYZzI6Pg.js`); staging `dist-development` `96ddce6` (from `87c7f63`).
   - **Live check (2026-12-21):** the home page loads without page errors; signed-out direct loads of `/settings/profile`, `/u/:username`, `/invite/:code` and `/oauth/consent?…` redirect to `/login?redirect=` with the path kept, before the page mounts.
2. **Live since 2026-12-16:** PTSPH-216, migration 057: `search_path` pinned on the public functions, and function `EXECUTE` narrowed to the roles that call each one. No app code changed.
   - **Database:** applied to staging on 2026-12-11 and to prod on 2026-12-14 (`20261214230833 057_function_grants`). Each apply came after a drift check and a rolled-back run of `supabase/tests/057_function_grants.sql` (107/107). The database advisor's mutable-`search_path` warnings are gone.
   - **Path to `main`:** #50 into `development` (`5860fc8`), then release #51 to `main` (`ef892a7`).
   - **Build:** `dist-main` `83c26fb`. The live bundle is still `index-Dmf6aA5m.js`, because the app code didn't change. Staging serves `dist-development` `453882c` (from `5860fc8`).
   - **Live check (2026-12-16):** the home page loads without page errors; a signed-out `/oauth/consent?…` goes to `/login?redirect=` with the path kept.
3. **Live since 2026-12-10:** PTSPH-213 (sign in to apps with Protosphere, release 1), PTSPH-214 (dependency updates), PTSPH-215 (Build Dist trigger). Releases #46 and #48; migration 056 on prod.
4. **PTSPH-213 is dormant until the OAuth server is on.** Per environment:
   - Dashboard → Authentication → OAuth Server on, Authorization Path `/oauth/consent`. It's appended to the Site URL, so check the Site URL.
   - Register each app under OAuth Apps: exact redirect URIs, confidential client.
   - Paste the client id in Admin → Integrations and decide "Trusted".
   - Chat-staging has it on (since 2026-12-04); prod doesn't yet. Hosted staging findings: the gateway wants an `apikey` on `/logout`, and hosted refuses OAuth tokens there, so an app's Protosphere session lasts until the member revokes the app (Settings → Connected apps).
   - **Local:** `config.toml` has `[auth.oauth_server] enabled = true`. `node scripts/oauth-dev-client.mjs create|list|delete` registers clients on the local stack.
5. **PTSPH-215:** `build-dist.yml` runs on every push to `development` or `main`, and no longer on `pull_request_target`. GitHub blocks that trigger on public repositories by default. Each dist commit names the exact source SHA it was built from.
6. **Contract:** the shared cookie, the sign-out marker and the OAuth consent flow are part of the cross-subdomain contract with Protocode Learn. If the marker's name, attributes or format change, change learn's reader too.
7. **Live smoke checks still to do (maintainer):**
   - as a non-admin member, a space with a required integration (the PTSPH-207 banner). First add a requirement to a space as its owner;
   - "Sign out" on one device keeps the other devices signed in (PTSPH-209).

## Not verified / behaviour changes to know about

- Profile/forum **custom CSS** drops `url()`, at-rules (`@media`, `@import`, …), `position: fixed|sticky` and CSS escapes. Pages relying on those render plainer.
- Page images/links accept only `http(s)` (images also same-origin `blob:` / raster `data:`); other schemes render without the URL.
- The only Tiptap component, `src/components/forum/PageEditor.vue`, is **not imported anywhere**. Mounted directly it works, but logs `[tiptap warn]: Duplicate extension names found: ['link']` (StarterKit v3 already bundles Link). Wire it up or delete it.
- `npm audit --audit-level=high` runs in `quality.yml` only, not in `build-dist.yml`: a new advisory fails the quality check without blocking deploys.
- The remote migration history records 050–057 under timestamp versions (the MCP's `apply_migration`, or the Management API for 057), not `050`…`057`. `supabase db push` would try to re-apply them; run `supabase migration repair` first, or keep applying through the MCP.

## Open, and why

- **Server-side enforcement** of the remaining community rules — ROADMAP Phase 1 (details shared privately with the maintainer; needs a design pass for the forum-promotion path).
- **Unread / realtime redesign** — ROADMAP Phase 2. Includes mention badges: in `ServerPage.vue` the channel-open watcher calls `markRead` before the async `scanForMentions` finishes, so the scan never counts anything; simply reordering would make it notify for the channel being opened — redesign rather than patch.
- **Sign-out via session expiry** doesn't run the full reset yet. `lib/sessionReset.ts` covers user-initiated sign-out and, since PTSPH-211, a sign-out made in a sibling app. ROADMAP Phase 2.
- **`auth_bridge` removal** — inventory: `supabase/functions/auth-bridge/`, `[functions.auth-bridge]` in `config.toml`, `AuthBridgePage.vue` + route, `bridge` namespace in `backend/types.ts` / `supabase-backend.ts` / `local.ts`, `IntegrationAuthMode` / `AuthBridgeClaims` / `AuthBridgeResult` / `signing_key` in `types.ts`, signing-key UI in `AdminIntegrationsPage.vue`, `IntegrationCard.vue`, `IntegrationConnectDialog.vue`; forward migration to drop `signing_key`, the `auth_mode` CHECK value and the bridge index; undeploy the function.
- **Cross-subdomain sign-in, long term** — a redirect-based sign-in with chat as the identity provider (ROADMAP vision #1). Release 1 is PTSPH-213 (deployed, dormant until the OAuth server is on; Supabase Auth's OAuth 2.1 server, beta); apps adopt it on their side, then the shared cookie is no longer needed.
- **CSP / security headers** — none set (hosting config). ROADMAP Phase 3.
- Tests under `src/test/**` are excluded from type-checking (`tsconfig.app.json`) — add a `tsconfig.vitest.json` as Protocode Learn has.

## Cross-subdomain SSO

`src/lib/supabase.ts` `makeHybridStorage` keeps the full session in localStorage and writes a script-readable cookie on `.protocode.xyz`; Protocode Learn exchanges it through its `protosphere-sso-exchange` function (JWKS-verified). Since PTSPH-210 (2026-11-23) it holds `encodeURIComponent(JSON.stringify({access_token, expires_at}))`, `max-age` = seconds until `expires_at`, `path=/; domain=.protocode.xyz; SameSite=Lax; Secure`. It's chunked as `<key>.0…` only above 3180 characters. Chat never restores its own session from the cookie. Learn's exchange trusts chat **prod** only by default (secret `PROTOSPHERE_TRUSTED_ISSUERS` to add staging). Rendering safety in either app matters to both.

Since PTSPH-211, both apps also share the sign-out marker `protocode-signout` (see above). Signing out of either app signs the browser out of both. Learn only exchanges the access-token cookie when it has no session of its own.

## Local tooling

- A local Supabase stack (`supabase_db_protocode-chat`, port 54322) is at migration **057** (054–056 applied 2026-12-04 with `supabase migration up --local`; 057 with psql plus a `schema_migrations` row, because Supabase CLI 3.x rejects this `config.toml`) and runs the OAuth server. `supabase/tests/055_access_control_hardening.sql` expects a DB at 053 (drop its `\i` lines on a newer DB); `supabase/tests/056_oauth_integration_trust.sql` runs on 055 or later and rolls back; `supabase/tests/057_function_grants.sql` applies 057 twice and rolls back.
- In Git Bash, prefix `docker exec … -f /tmp/x.sql` with `MSYS_NO_PATHCONV=1`.
- Sanitiser tests run under jsdom (`// @vitest-environment jsdom`): happy-dom mis-iterates after node removal and leaves elements DOMPurify removed in real browsers.
- `.mcp.json` MCP servers need `SUPABASE_CHAT_TOKEN`.
