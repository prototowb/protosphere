# Session Handoff

> **Rolling document.** Replace contents each session — this is "what the next session needs to know," not a permanent log. For long-term project state, see `PROJECT_STATUS.md`.

**Updated**: 2026-12-30
**Last session focus**: new accounts join the home space (PTSPH-238, migration 075). Before that: muting, categories, roles for new members, lifting bans, signing up (PTSPH-237, migration 074). Before that: extra roles count for messages and channels, deleting polls and events (PTSPH-236, migration 073). Before that: giving roles to members, rules for polls and events (PTSPH-235, migration 072). Before that: roles, kicking and the buttons of moderators (PTSPH-234, migration 071). Before that: one rule for banning, removing and changing members (PTSPH-233, migration 070). Before that: membership rules for roles and invite codes (PTSPH-230, migration 068), public profile fields (PTSPH-231, 069), clean address after signing in (PTSPH-232). Before that: forum write rules (PTSPH-228, 066) and two sources for boards (PTSPH-229, 067); release #64 (2026-12-29): boards and the database changes of PTSPH-221, 223, 224, 225 and 227. Before that: PTSPH-218 and PTSPH-219 (2026-12-23); PTSPH-217 (2026-12-17); PTSPH-216 (2026-12-16); PTSPH-213, 214 and 215 (2026-12-10).

---

## Start here

0. **Open decision, before any more work on boards:** whether boards stay part of this app, or move to Protocode Learn and are shown here through the integration (profile fields), like its other learning data.
0. **Live since 2026-12-30: PTSPH-238** (#79, release #80), migration 075: new accounts join the home space, see PROJECT_STATUS.md. **Test accounts on staging join its home space too**; delete their membership with them.
0. **Live since 2026-12-30: PTSPH-237** (#77, release #78), migration 074, see PROJECT_STATUS.md and PROJECT_ARCHITECTURE.md § "Muting, categories and roles for new members" and § "New accounts". On any other database, apply 074 before deploying the app. New accounts are made with GitHub only until the instance sends mail through its own SMTP server (then set `VITE_EMAIL_SIGN_UP=true`) or Google is switched on (then its button appears by itself).
0. **Live since 2026-12-30: PTSPH-236** (#75, release #76), extra roles count for messages and channels, deleting polls and events, see PROJECT_STATUS.md and PROJECT_ARCHITECTURE.md § "Messages and channels". Migration 073 is on staging and production since 2026-12-30. On any other database, apply it before deploying the app.
0. **Live since 2026-12-30: PTSPH-235** (#73, release #74), giving roles in the member window and rules for polls and events, see PROJECT_STATUS.md and PROJECT_ARCHITECTURE.md § "Giving roles, polls and events". Migration 072 is on staging and production since 2026-12-30. On any other database, apply it before deploying the app.
0. **Live since 2026-12-30: PTSPH-234** (#71, release #72), migration 071, see PROJECT_STATUS.md and PROJECT_ARCHITECTURE.md § "Roles and kicking". On any other database, apply 071 before deploying the app.
0. **Live since 2026-12-30: PTSPH-233** (#69, release #70), migration 070, see PROJECT_STATUS.md. A ban ends the membership through a trigger, so the app only adds the ban. On any other database, apply 070 before deploying the app.
0. **Live since 2026-12-29: PTSPH-230, 231 and 232** (#67, release #68), migrations 068 and 069, see PROJECT_STATUS.md. **A new column of `profiles` is closed to signed-out visitors unless its migration grants it to `anon`.** People join a space with `join_space(code)`, or directly if it is public. On any other database, apply 068 right before deploying the app.
0. **Live since 2026-12-29: PTSPH-228 and PTSPH-229** (#65, release #66), migrations 066 and 067. On production 067 is recorded before 066; they don't depend on each other. **A new column of `forum_posts` or `forum_comments` that the app writes needs its own `GRANT`** (see PROJECT_ARCHITECTURE.md § "Forum write rules"). The `065` suite covers 067 too and needs it.
0. **Live since 2026-12-29: boards (PTSPH-226)** at `/boards`, migration 065. 065 is on staging and prod since 2026-12-29. **On any other database, apply it before deploying the app**: the community settings page writes `home_space_id`. Nobody can publish until the community owner has chosen the home space (set by the migration if there is exactly one space). See PROJECT_ARCHITECTURE.md § "Boards".
0. **Live since 2026-12-29:** migrations 060 (PTSPH-223), 061 (PTSPH-221), 062 (PTSPH-224), 063 (PTSPH-225) and 064 (PTSPH-227). No app code changes, except that the workflow `cleanup.yml` is gone.
   - **Who may do what now:** people join a space as `member`; `owner` only in a space that belongs to them. Community settings and `account_status` belong to the community owner; only a space's owner hands it over. Reports and audit log entries without a space belong to the community owner.
   - **Checks:** after a drift check and rolled-back runs, suites 058–064 pass on staging and prod, before and after the apply (190 checks). A signed-in run over staging's API passed too. Staging and prod have identical rules, functions, triggers, tables and columns.
   - **Hosted suites:** remove the `\i` lines, one run at a time per project.
1. **Live since 2026-12-23:** PTSPH-218 (migration 058, RLS helper functions in schema `private`) and PTSPH-219 (migration 059, the two integration RPCs need a session). No app code changed.
   - **New policies and functions must call the helpers schema-qualified**, e.g. `private.is_server_member(server_id, auth.uid())`. Never add `private` to the API's exposed schemas. See PROJECT_ARCHITECTURE.md § "Policy helper functions".
   - **Database:** both applied to staging and prod on 2026-12-22 (prod: `20261222185632`, `20261222185636`), after a drift check and rolled-back runs of `supabase/tests/058_…sql` (90/90) and `059_…sql` (14/14); both suites passed again after the apply.
   - **Running the 058 suite on hosted:** it needs a profile outside the space. Both hosted projects have none, so remove one membership inside the suite's own rolled-back transaction, before the fixtures.
   - **Path to `main`:** #56 and #57 into `development` (`5bfdd9f2`), then release #58 to `main` (`c17f2163`).
   - **Build:** `dist-main` `546f5dc0`. The live bundle is still `index-DYZzI6Pg.js`, because the app code didn't change. Staging: `dist-development` `25dbe4c2` (from `5bfdd9f2`).
   - **Live check (2026-12-26):** home, login and register render; signed-out deep links go to `/login?redirect=` with the path kept; no page errors or failed requests. Signed in, only staging was checked over HTTP; prod was covered by the suites.
2. **Live since 2026-12-17:** PTSPH-217, the router guard waits for the initial auth state.
   - Protected routes wait until the stored session has loaded (public routes still pass at once). Signed out, a direct load goes to `/login?redirect=<path>` before the page mounts. Signed in, there's no login flash or error state while a token refresh runs. After 10 s (`AUTH_LOADING_TIMEOUT_MS` in `src/stores/auth.ts`) the visitor counts as signed out, and a late session still signs them in. While waiting, the screen is blank; a splash would be a separate UX ticket.
   - **Behaviour change:** a signed-out direct load of an unknown path or of `/invite/:code` now goes to `/login?redirect=`. `/404` itself still renders.
   - **Path to `main`:** #53 into `development` (`87c7f63`), then release #54 to `main` (`a6465b9`). Staging check before the release: 24/24.
   - **Build:** `dist-main` `4a27418` (bundle `index-DYZzI6Pg.js`); staging `dist-development` `96ddce6` (from `87c7f63`).
   - **Live check (2026-12-21):** the home page loads without page errors; signed-out direct loads of `/settings/profile`, `/u/:username`, `/invite/:code` and `/oauth/consent?…` redirect to `/login?redirect=` with the path kept, before the page mounts.
3. **Live since 2026-12-16:** PTSPH-216, migration 057: `search_path` pinned on the public functions, and function `EXECUTE` narrowed to the roles that call each one. No app code changed.
   - **Database:** applied to staging on 2026-12-11 and to prod on 2026-12-14 (`20261214230833 057_function_grants`). Each apply came after a drift check and a rolled-back run of `supabase/tests/057_function_grants.sql` (107/107). The database advisor's mutable-`search_path` warnings are gone.
   - **Path to `main`:** #50 into `development` (`5860fc8`), then release #51 to `main` (`ef892a7`).
   - **Build:** `dist-main` `83c26fb`. The live bundle is still `index-Dmf6aA5m.js`, because the app code didn't change. Staging serves `dist-development` `453882c` (from `5860fc8`).
   - **Live check (2026-12-16):** the home page loads without page errors; a signed-out `/oauth/consent?…` goes to `/login?redirect=` with the path kept.
4. **Live since 2026-12-10:** PTSPH-213 (sign in to apps with Protosphere, release 1), PTSPH-214 (dependency updates), PTSPH-215 (Build Dist trigger). Releases #46 and #48; migration 056 on prod.
5. **PTSPH-213 is dormant until the OAuth server is on.** Per environment:
   - Dashboard → Authentication → OAuth Server on, Authorization Path `/oauth/consent`. It's appended to the Site URL, so check the Site URL.
   - Register each app under OAuth Apps: exact redirect URIs, confidential client.
   - Paste the client id in Admin → Integrations and decide "Trusted".
   - Chat-staging has it on (since 2026-12-04); prod doesn't yet. Hosted staging findings: the gateway wants an `apikey` on `/logout`, and hosted refuses OAuth tokens there, so an app's Protosphere session lasts until the member revokes the app (Settings → Connected apps).
   - **Local:** `config.toml` has `[auth.oauth_server] enabled = true`. `node scripts/oauth-dev-client.mjs create|list|delete` registers clients on the local stack.
6. **PTSPH-215:** `build-dist.yml` runs on every push to `development` or `main`, and no longer on `pull_request_target`. GitHub blocks that trigger on public repositories by default. Each dist commit names the exact source SHA it was built from.
7. **Contract:** the shared cookie, the sign-out marker and the OAuth consent flow are part of the cross-subdomain contract with Protocode Learn. If the marker's name, attributes or format change, change learn's reader too.
8. **Live smoke checks still to do (maintainer):**
   - as a non-admin member, a space with a required integration (the PTSPH-207 banner). First add a requirement to a space as its owner;
   - "Sign out" on one device keeps the other devices signed in (PTSPH-209).

## Not verified / behaviour changes to know about

- Profile/forum **custom CSS** drops `url()`, at-rules (`@media`, `@import`, …), `position: fixed|sticky` and CSS escapes. Pages relying on those render plainer.
- Page images/links accept only `http(s)` (images also same-origin `blob:` / raster `data:`); other schemes render without the URL.
- The only Tiptap component, `src/components/forum/PageEditor.vue`, is **not imported anywhere**. Mounted directly it works, but logs `[tiptap warn]: Duplicate extension names found: ['link']` (StarterKit v3 already bundles Link). Wire it up or delete it.
- `npm audit --audit-level=high` runs in `quality.yml` only, not in `build-dist.yml`: a new advisory fails the quality check without blocking deploys.
- The remote migration history records 050–059 under timestamp versions (the MCP's `apply_migration`, or the Management API for 057), not `050`…`059`. `supabase db push` would try to re-apply them; run `supabase migration repair` first, or keep applying through the MCP.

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

- A local Supabase stack (`supabase_db_protocode-chat`, port 54322) is at migration **075** (054–056 applied 2026-12-04 with `supabase migration up --local`; 057–075 with psql plus a `schema_migrations` row, because Supabase CLI 3.x rejects this `config.toml`) and runs the OAuth server. `supabase/tests/055_access_control_hardening.sql` expects a DB at 053 (drop its `\i` lines on a newer DB); `supabase/tests/056_oauth_integration_trust.sql` runs on 055 or later and rolls back; `057_function_grants.sql` is historical from 058 on (see its header). `058_…sql` and `059_…sql` apply their migration twice and roll back; drop their `\i` lines on a DB that already has it.
- In Git Bash, prefix `docker exec … -f /tmp/x.sql` with `MSYS_NO_PATHCONV=1`.
- Sanitiser tests run under jsdom (`// @vitest-environment jsdom`): happy-dom mis-iterates after node removal and leaves elements DOMPurify removed in real browsers.
- `.mcp.json` MCP servers need `SUPABASE_CHAT_TOKEN`.
