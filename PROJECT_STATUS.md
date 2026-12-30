# PROJECT STATUS - Protosphere Community Platform

> **Single Source of Truth** for project state

## Current State

```yaml
project_phase: "Active Development — Integrations Framework Live + Cross-Subdomain SSO Shipped"
protogear_enabled: true
framework: "Vue 3 + TypeScript 5.9 + Vite 7 + Tailwind CSS 4 + Pinia + Supabase"
project_type: "Single-Community Communication Platform"
initialization_date: "2026-02-20"
current_milestone: "Cross-subdomain SSO + Protocode Learn integration live on prod"
local_supabase: true
session_handoff: "SESSION_HANDOFF.md — short, rolling, read first each session"
```

**Latest deploy state (2026-12-30)**:
- **Live:** release #80: new accounts join the home space (PTSPH-238). staging-chat.protocode.xyz serves the same code. Each commit on `dist-main` and `dist-development` names the commit it was built from.
- **Sign in to apps with Protosphere** (PTSPH-213) is deployed. The consent page is unused until the project's OAuth server is switched on (Dashboard → Authentication → OAuth Server) and an app is registered.
- **Live check 2026-12-30:** signing up offers GitHub only and leads to GitHub; the home, login and register pages render without errors; signed-out direct loads of `/boards`, the editor, an invite link, the community settings and the direct messages go to `/login?redirect=` with the path kept; a failed sign-in leaves no token in the address. Signed in, spaces, invite codes, bans, kicking, giving roles, the role editor, what extra roles may do with messages, channels and categories, muting, lifting bans, joining with the roles for new members, polls, events, boards and forum comments were checked on staging.
- Migrations 050–075 are applied to both Supabase projects (060–070: production 2026-12-29, 071–075: 2026-12-30). 058 and 059 went to staging and prod on 2026-12-22, after a drift check and rolled-back runs of their test suites.
- Single sign-out (PTSPH-211) and the return redirect (PTSPH-212) have been live since 2026-11-24.
- Auth uses hybrid storage: the full session in `localStorage`, plus a shared `.protocode.xyz` cookie that Protocode Learn exchanges through its `protosphere-sso-exchange` function. Since PTSPH-210 (2026-11-23) that cookie holds only the access token and its expiry.
- CI publishes builds to the orphan `dist-development` / `dist-main` branches on every push to `development` / `main` (since PTSPH-215), and Netcup pulls from those.
- The Protocode Learn integration is registered on both environments.
- `auth_bridge` mode is implemented but unreachable and deprecated.

See `SESSION_HANDOFF.md` for the rolling work-in-progress state.

## Vision Pivot (2026-02-22)

Protosphere is evolving from a generic multi-server Discord clone into **the central communication hub for a single online community**. Key shifts:

- **Hybrid community**: public-facing spaces + private areas for trusted members
- **Servers → Spaces**: sub-communities within one shared identity
- **Custom roles**: replace fixed 4-tier hierarchy with granular permission bitfields
- **Community identity**: branding, onboarding, moderation, engagement features
- M10 (basic Supabase integration) is superseded — real-time work moves to M15

## Architecture

```
composables → backend (interface) → local.ts | supabase-backend.ts
lib/         ← domain layer: pure functions, types, repository contract
```

Backend adapter auto-detects mode via `VITE_SUPABASE_URL` env var. Local mode uses localStorage, Supabase mode wraps the real client. Composables are backend-agnostic. Local Supabase via Docker for dev.

**DDD layering** (see `docs/DDD_CONVENTIONS.md`): `src/lib/` = domain services and types; `src/composables/` = application layer; `src/stores/` = state; `src/components/` + `src/pages/` = presentation.

**Testing:** Vitest + @vue/test-utils + happy-dom. `npm run test:unit` (fast, lib-only) / `npm run test:run` (full suite). Coverage enforced per-file on domain functions (90–95%). 226 tests, all green. Backend contract test in `src/test/lib/backend-contract.test.ts` covers local backend; structured to extend to Supabase once a test fixture is available.

---

## Active Tickets

### PTSPH-238 — New accounts join the home space ✅ deployed 2026-12-30 (#79, #80)

Migration **075**: somebody who creates an account becomes a member of the community's home space, with its roles for new members, if the space is public and registration is open. The app opens it after the welcome tour; before, somebody without an invite link ended on an empty page. The community settings say so next to the home space.

- **Database:** on staging and production since 2026-12-30 (`20261230134020`, `20261230134405`), after a drift check and rolled-back runs of all suites.
- **Suite** `075_join_home_space.sql`: 11 checks.
- **On any other database**, 075 can be applied before or after deploying the app.

### PTSPH-237 — Muting, categories, roles for new members, lifting bans; signing up ✅ deployed 2026-12-30 (#77, #78)

Migration **074**: the base roles moderator and admin mute, like roles with "Mute Members", and a mute holds in the database for messages, forum posts, comments and polls. "Manage Categories", "Auto-assign to new members" and "Manage Bans" do what they say. A new account no longer fails when its name is taken or too long, and its username comes from the provider instead of the email address.

- **App:** Mute and Unmute in the member window and the menu; a refused message is kept in the input and the reason shown; the role editor says what everybody who joins will be able to do; Unban only for people who may; "Server Settings" also for people who can change only roles or bans. `/register` and `/login` show only the ways that work on the instance, and the sign-up page leads back to an invite.
- **Database:** on staging and production since 2026-12-30 (`20261230094326`, `20261230094707`), after a drift check and rolled-back runs of all suites.
- **Suite** `074_muting_categories_default_roles_sign_up.sql`: 171 checks. `058` needs 074 now. The older app works with it.
- **On any other database**, apply 074 before deploying the app. An instance with its own SMTP server sets `VITE_EMAIL_SIGN_UP=true` to keep the sign-up form with email and password.

### PTSPH-236 — Extra roles count for messages and channels; deleting polls and events ✅ deployed 2026-12-30 (#75, #76)

Migration **073**: "Manage Messages" and "Manage Channels" now do in the database what the app shows. Authors change the text of a message, those who moderate pin and delete it; messages stay in their channel and channels in their space. Authors and those who moderate delete polls and events. The app marks your own vote and your reply to an event after a reload, and says so when a message or a channel can't be changed.

- **Database:** on staging and production since 2026-12-30, after a drift check and rolled-back runs of all suites. Suite `073_message_and_channel_permissions.sql`: 113 checks. `058` and `072` need 073 now. The older app works with it.
- **On any other database**, apply 073 before deploying the app.

### PTSPH-235 — Giving roles to members; rules for polls and events ✅ deployed 2026-12-30 (#73, #74)

The member window shows a person's extra roles, and people who may hand them out give and take them there. Until now custom roles, "Publish Boards" included, could only be given through the API. Migration **072**: writing polls, votes, events and replies needs membership, as reading does; moderators close polls of others, and a closed poll stays closed; roles go to members of their space only. The app says so when a vote, a poll, an event or a reply can't be saved.

- **Database:** on staging and production since 2026-12-30 (`20261230072906`, `20261230073100`), after a drift check and rolled-back runs of all suites. Suite `072_poll_and_event_rules.sql`: 91 checks. The older app works with it.
- **On any other database**, apply 072 before deploying the app.

### PTSPH-234 — Roles, kicking and the buttons of moderators ✅ deployed 2026-12-30 (#71, #72)

Migration **071**: people with Manage Roles hand out what they hold themselves; moderators and roles with Kick Members remove plain members; of a membership only role and nickname can be changed. Moderators keep their buttons when they also have a custom role, the role editor shows what somebody can change, and the app says so when a kick fails.

Suite: `supabase/tests/071_role_and_kick_rules.sql` (120 checks). The suites 058 and 070 follow the new rules and need 071. Apply 071 before deploying the app; the older app works with it.

### PTSPH-233 — One rule for banning, removing and changing members ✅ deployed 2026-12-30 (#69, #70)

Migration **070**: the owner, admins and roles with Ban Members ban people; the space's owner is out of reach, and people who may ban are for the owner only. A ban ends the membership in the same step. The app hides the buttons that wouldn't work and says so when a ban fails.

Suite: `supabase/tests/070_ban_and_member_rules.sql` (70 checks). Suite 058 follows the new rule and needs 070. Apply 070 before deploying the app; the older app works with it.

### PTSPH-230, 231, 232 — Membership rules, public profile fields, clean address after signing in ✅ deployed 2026-12-29 (#67, #68)

- **PTSPH-230**, migration **068**: roles count for members only, invite codes are checked by the database, creating a private space works, and the owner of a community that is set up doesn't change by itself.
- **PTSPH-231**, migration **069**: signed out, a profile shows username, display name and picture.
- **PTSPH-232**: after a sign-in or an email link the session no longer stays in the address.

On any other database: 068 drops `servers.invite_code`, which the older app reads, so deploy the app right after it. Suite: `supabase/tests/068_space_membership_rules.sql` (64 checks, covers 069). The suites 058, 062, 063 and 065 follow the new rules and need 068.

### PTSPH-228 — Write rules of the forum ✅ deployed 2026-12-29 (#65, #66)

Migration **066**: writing in the forum needs membership in the post's space, as reading does, and users write only the columns the app uses. No app code changes. See PROJECT_ARCHITECTURE.md § "Forum write rules". Rolled-back suite: `supabase/tests/066_forum_write_rules.sql` (49 checks).

### PTSPH-229 — Boards need two sources ✅ deployed 2026-12-29 (#65, #66)

A published board needs an introduction, at least **two** sources (before: three) and a note on each. Migration **067** and the matching hints in the app. Checked by `supabase/tests/065_boards.sql` (134 checks), which now covers 065 and 067.

### PTSPH-226 — Boards ✅ deployed 2026-12-29 (#63, #64)

Hand-picked collections of sources with a note on each, at `/boards`: list, board page, editor, publishing, copying, discussing in the forum, reporting, and hiding by moderators. The community owner chooses the home space in the community settings; new role permission **Publish Boards** (bit 36), in no preset. Migration **065**, see PROJECT_ARCHITECTURE.md § "Boards". Rolled-back suite: `supabase/tests/065_boards.sql` (131 checks). Applied to staging and production 2026-12-29.

With it: web addresses in forum threads and comments are links, and the navigation offers community administration to the community owner only, as the database has it since 064.

### PTSPH-227 — Community settings, registrations and space ownership ✅ deployed 2026-12-29 (#62, #64)

Migration **064**: community settings and `account_status` belong to the community owner, and a space's `owner_id` to the owner of the space. Roles belong to one space and don't count for the community as a whole. The setup wizard is unchanged. Rolled-back suite: `supabase/tests/064_community_administration.sql` (16 checks). Applied to staging and production 2026-12-29. No app code changes.

### PTSPH-225 — Reports and audit log entries without a space ✅ deployed 2026-12-29 (#62, #64)

Deleting a space keeps its reports and audit log entries and clears their `server_id`. Migration **063** gives these rows to the community owner. Rows of an existing space are unchanged. Rolled-back suite: `supabase/tests/063_moderation_rows_without_space.sql` (14 checks). Applied to staging and production 2026-12-29. No app code changes.

### PTSPH-224 — Insert rule of space members ✅ deployed 2026-12-29 (#62, #64)

Migration **062** states who may add which membership row: the owner of a space as `owner` or `member`, everybody else as `member` of a public or restricted space they aren't banned from. Other roles are given afterwards by an admin of the space. Same calls as before, so no app code changes. Rolled-back suite: `supabase/tests/062_member_insert_rule.sql` (20 checks). Applied to staging and production 2026-12-29. Suite 058 now counts only the policies of the five helpers that 058 moved.

### PTSPH-223 — Message retention scheduled in the database ✅ deployed 2026-12-29 (#60, #64)

Migration **060** schedules `cleanup_expired_messages()` with `pg_cron`, nightly at 02:00 UTC, and replaces the GitHub Actions workflow `cleanup.yml` (removed). The job needs no service key outside the project. The function now also keeps every message that a forum post was made from, whatever its `expires_at`; its grants and the retention periods are unchanged. Rolled-back suite: `supabase/tests/060_message_retention_schedule.sql` (19 checks). Applied to staging 2026-12-28 and to production 2026-12-29. The scheduled job's first run on staging succeeded (2026-12-29 02:00 UTC). No app code changes.

### PTSPH-218 — RLS helper functions in schema `private` ✅ deployed 2026-12-23 (#56, #58)

Migration **058** moves `is_server_member`, `has_role_or_above`, `is_dm_member`, `user_has_permission` and `is_registration_moderator` from `public` to `private`, which the Data API does not serve. Policies refer to functions by OID, so all 44 that use them are unchanged. `guard_profile_update` now calls `private.is_registration_moderator`. New policies must use the schema-qualified names. Rolled-back suite: `supabase/tests/058_rls_helpers_private_schema.sql` (90 checks). No app code changes.

### PTSPH-219 — Integration RPCs for signed-in callers ✅ deployed 2026-12-23 (#57, #58)

Migration **059** makes `get_connectable_integrations` and `get_public_user_integrations` callable by `authenticated` and `service_role` only. Possible since PTSPH-217, because every caller now runs with a session. Rolled-back suite: `supabase/tests/059_integration_rpc_grants.sql` (14 checks). No app code changes.

### PTSPH-221 — New functions start without API access ✅ deployed 2026-12-29 (#61, #64)

Migration **061** changes the default privileges for functions created by `postgres`: a new function in `public` is executable by `service_role` only, and the migration that creates it grants the roles that call it. Existing functions keep their grants. See PROJECT_ARCHITECTURE.md § "Function grants". Rolled-back suite: `supabase/tests/061_default_function_privileges.sql` (17 checks). Applied to staging 2026-12-28 and to production 2026-12-29. No app code changes.

### PTSPH-217 — Wait for the initial auth state before guarding routes ✅ deployed 2026-12-17 (#53, #54)

The router guard waits for the stored session to load before it decides on a protected route. Public routes (login, register, password reset, invite and auth-bridge links) still pass at once. A signed-out direct load of a protected page goes to `/login?redirect=<path>` before the page mounts; a signed-in load no longer flashes the login page or an error while the session restores. If the auth state isn't known after 10 s (`AUTH_LOADING_TIMEOUT_MS`), the visitor counts as signed out; a session that arrives later still signs them in. A session ended in a sibling app at start settles as signed out at once. Behaviour change: a signed-out direct load of an unknown path or of `/invite/:code` now goes to `/login?redirect=` (in-app navigation already did). Tests: `src/test/lib/router-guard.test.ts`, `src/test/stores/auth.test.ts`, `src/test/composables/useAuth.test.ts` (558 tests in total). Staging check before the release: 24/24.

### PTSPH-216 — Function grants and search_path ✅ deployed 2026-12-16 (#50, #51)

Migration **057** pins `search_path` on the public functions that lacked one and narrows `EXECUTE` to the roles that call each function. Trigger functions lose API `EXECUTE` (Postgres doesn't check it when a trigger fires; `handle_new_user` keeps an explicit `supabase_auth_admin` grant). The RLS helpers keep their grants. `use_community_invite` is `authenticated` only; the nightly cleanup and `get_member_role` are `service_role` only. Bodies, volatility and `SECURITY DEFINER` are unchanged, and the migration is idempotent. Rolled-back suite: `supabase/tests/057_function_grants.sql` (107 checks: grants and settings, signed-out, member, DM and permission-gated reads, the RPCs, new-account profile creation, the forum counter triggers). No app code changes.

### PTSPH-215 — Build dist-main on push to main ✅ deployed 2026-12-10 (#47, #48)

GitHub now blocks the `pull_request_target` trigger on public repositories by default, so the production build for release #46 failed at startup. `build-dist.yml` now runs on the push a merged PR makes (`development` → `dist-development`, `main` → `dist-main`) and checks out the pushed commit.

### PTSPH-214 — Dependency updates ✅ deployed 2026-12-10 (#45, #46)

`dompurify` 3.5.1 and `ws` 8.23.1; the Quality workflow's runtime audit passes again.

### PTSPH-213 — Sign in to apps with Protosphere (release 1) ✅ deployed 2026-12-10 (#44, #46)

A Protosphere instance can act as an OAuth 2.1 sign-in provider (Supabase Auth's OAuth server) for the apps its admin registers. Purely additive; nothing existing changes behaviour.

- **Consent page** `/oauth/consent` (`OAuthConsentPage.vue`, `lib/oauthConsent.ts`, `lib/oauthApps.ts`): a trusted app is approved without a prompt; any other app gets a one-time prompt with its name, the requested scopes and "<App> keeps its own account for you; Protosphere only confirms who you are." Stored consent makes later sign-ins zero-click. An expired or used request (10 min) shows an error state with a way back. Signed-out visitors go through `/login?redirect=` (password and Google/GitHub). The redirect back carries `chat_sid`.
- **Per-instance trust** (migration **056**): `integrations.oauth_client_id` (unique) and `oauth_trusted` (default false), written by the community owner only (054's policy). The consent page reads trust through `get_oauth_client_trust(text)` (authenticated only; trusted only for an enabled integration). Rolled-back suite: `supabase/tests/056_oauth_integration_trust.sql`.
- **Admin → Integrations**: "OAuth client id" and "Trusted: sign in without a prompt", with help text pointing at the Supabase dashboard (Authentication → OAuth Apps).
- **Settings → Connected apps**: lists the apps a member signs in to with Protosphere and revokes them. The app keeps its own account and data. A trusted app can sign the member in again without asking, and the revoke text says so; to stop it, an admin changes its trust or deletes its OAuth client.
- **Config**: `[auth.oauth_server] enabled = true`, path `/oauth/consent` (local). Hosted projects: Dashboard → Authentication → OAuth Server, same path; register each app under OAuth Apps. Local helper: `scripts/oauth-dev-client.mjs`.
- 533 tests.

### PTSPH-211 — Single sign-out across protocode.xyz ✅ deployed 2026-11-24 (#39, #42)

Signing out in chat or in Protocode Learn should sign this browser out of both, the same way one sign-in covers both. Today each app keeps its own session. Chat's side: when the stored session ends (sign-out, or a refresh the server rejects), record the ended session in a small shared sign-out marker on `.protocode.xyz`. On load and when the tab becomes visible, sign out locally if a sibling app has marked this session as ended. Learn's side is PROJ-209. The protocol goes into the workspace contracts before either side ships.

### PTSPH-212 — Return to the sibling app after sign-in ✅ deployed 2026-11-24 (#40, #42)

Protocode Learn's "Sign in via Protosphere" opens `/login`, which then lands on `/channels/@me`, so the user has to find their way back to learn. `/login?redirect=` accepts in-app paths only. Also accept `https://*.protocode.xyz` targets through a strict allowlist (exact host suffix, https only, no other schemes or hosts), so that a sign-in started on learn returns there.

### PTSPH-206 — Hardening pass (2026-11-17) ✅ deployed 2026-11-21

Merged via #28 (→ `development`) and #29 (→ `main`); `dist-main` rebuilt 2026-11-21. Migration 055 applied in production first (2026-11-20), and on staging on 2026-11-23. Real CI type-check (`vue-tsc -b`; the old command checked no files), Node 22, runtime `npm audit` gate; dependency advisories cleared; user-content rendering consolidated and hardened (`lib/formatters`, `lib/pageSanitize`); migration **055** access-control hardening with a rolled-back regression suite (`supabase/tests/055_access_control_hardening.sql`); integration fetch hardening and server-side field visibility (`get_public_user_integrations()`); full reset on user-initiated sign-out. 319 tests. Roadmap: [`docs/ROADMAP.md`](docs/ROADMAP.md).


### PTSPH-207 — Space-requirements banner never shows for members ✅ deployed 2026-11-21 (#31, #34)

`useSpaceRequirements.getMissingRequirements` loads integrations with `backend.integrations.list()`, which reads the `integrations` table directly. Since migration 054 that table is readable only by its owner, so regular members get an empty list and never see which integrations a space requires. Fix: use `listConnectable()` (`get_connectable_integrations()`), and add a test for a non-admin member.

### PTSPH-208 — Logout: always clear the local session ✅ deployed 2026-11-21 (#32, #34)

If the sign-out request fails (e.g. offline), `useAuth.logout()` still resets the app to `/login`, but the stored session may survive. Clear the local session (localStorage and the shared `.protocode.xyz` cookie) in a fallback, so the user is really signed out locally even when the request fails. Verify with a test that simulates a failing `signOut()`.

### PTSPH-209 — "Sign out" ends only this device's session ✅ deployed 2026-11-21 (#33, #34)

`logout()` called `signOut()` without options, and supabase-js defaults that to scope `global`, so "Sign out" also ended the user's sessions on every other device, the same as "Sign out everywhere". `logout` now passes `scope: 'local'`; `logoutGlobal` stays global. Covered in `src/test/lib/supabase-logout.test.ts`.

### PTSPH-210 — Minimal, short-lived shared session cookie ✅ deployed 2026-11-23 (#35, #36)

The `.protocode.xyz` cookie now holds only `{access_token, expires_at}`, and its `max-age` matches the token's expiry. Chat reads its own session from localStorage only, and every page load re-syncs the cookie, which also replaces cookies written by earlier builds. 20 new tests in `src/test/lib/supabase-session-cookie.test.ts` (354 in total).

Shipped after Protocode Learn's reader for this format (PROJ-205) went live. If chat hasn't refreshed its token within the token lifetime (supabase-js refreshes only in a visible tab), the cookie is gone and learn shows its own sign-in.

### Integrations Framework ✅ (post-M25, 2026-05-02)

**Goal:** Allow external apps (e.g. a learning platform) to expose user data to Protosphere via a standard API contract. Admins register integrations, users connect accounts, spaces can mandate fields as join requirements. Data is pulled and cached with TTL.

**Architecture:** Pull-with-cache — Protosphere calls the external API, stores result in `synced_data` JSONB, refreshes on demand or when TTL expires. Three-layer visibility: admin schema → user per-field → space requirements.

| Area | What was built | Status |
|------|---------------|--------|
| DB schema | 5 tables: `integrations`, `integration_field_schemas`, `user_integrations`, `user_field_visibility`, `space_integration_requirements` (migration 050) | ✅ Done |
| DB: api_key | `api_key` column on `integrations` for gateway auth (migration 051) | ✅ Done |
| DB: app_url | `app_url` column on `integrations` for dev auth flow (migration 052) | ✅ Done |
| DB: sign in with Protosphere | `oauth_client_id`, `oauth_trusted` on `integrations` + `get_oauth_client_trust()` (migration 056, PTSPH-213) | ✅ Done |
| Backend (both) | `integrations`, `userIntegrations`, `integrationFieldSchemas`, `spaceRequirements` namespaces; TTL staleness check in `getPublicUserData` | ✅ Done |
| Types | `Integration`, `UserIntegration`, `IntegrationFieldSchema`, `UserFieldVisibility`, `SpaceIntegrationRequirement` in `types.ts` | ✅ Done |
| Admin UI | `AdminIntegrationsPage.vue` — list/create/edit integrations; hybrid field discovery (fetch from API or add manually); enable/disable with error handling; test connection with real HTTP status | ✅ Done |
| User UI | Settings page: connect/disconnect (with confirmation) + manual sync; last-synced timestamp; dev-only "Open" button for seamless app auth | ✅ Done |
| Profile display | `UserProfilePage.vue` integration data section; per-field visibility; loading skeleton; type-safe field rendering with unknown type fallback | ✅ Done |
| Space requirements | `useSpaceRequirements.ts`; dismissible banner in `ServerPage.vue` showing missing fields | ✅ Done |
| Docs | `INTEGRATIONS.md` — full guide for external devs; `DEV_AUTH_CONTRACT.md` — dev auth handoff contract; README section | ✅ Done |
| Local testing | Dev auth bridge (`/dev/auth?user_id=`), seed script, JWKS-based cross-project JWT verification, one-click "Open" button | ✅ Done |

**Migrations:** `050_integrations.sql`, `051_integration_api_key.sql`, `052_integration_app_url.sql`, `053_auth_bridge.sql`

**Key technical decisions:**
- Auth mode `same_domain_cookie` → send Protosphere Bearer JWT + `apikey` header; external API verifies via JWKS
- `api_key` field stores the external app's publishable key (needed for Supabase Edge Function gateway)
- `app_url` field enables one-click dev auth (dev-only "Open" button, tree-shaken from production)
- `?schema=true` unauthenticated endpoint for admin field discovery
- Cross-project JWT: ES256 tokens verified via `createRemoteJWKSet` from issuer's JWKS endpoint (`host.docker.internal` locally)
- `auth_bridge` mode: federated login via HMAC-SHA256 signed JWT redirect (see Auth Bridge section below)

---

### Auth Bridge (post-Integrations, 2026-05-06) — ⚠️ DEPRECATED, unreachable (2026-08-04)

Implemented but never activated: the only configured integration (`protocode-learn`) uses
`auth_mode = 'same_domain_cookie'`, so `/auth/bridge`'s `handleValidate` rejects it outright. It's
also the wrong direction for the product vision — this flow has the external app assert identity
and Protosphere provision from it, the reverse of "auth via Protosphere." The mechanism that
actually works is `protosphere-sso-exchange` on the learn platform side (Protosphere as identity
provider, JWKS-verified, no shared secret) — see `SESSION_HANDOFF.md` for the full picture. Do not
plan further work around activating this flow; removal is a separate low-priority cleanup task.

**Goal:** External apps can send their users to Protosphere via a signed JWT redirect. Protosphere validates the JWT, finds or creates the user account, and logs them in — one-click federated login.

| Area | What was built | Status |
|------|---------------|--------|
| DB schema | `signing_key` on integrations, `auth_bridge` CHECK value, bridge lookup index (migration 053) | ✅ Done |
| Edge Function | `supabase/functions/auth-bridge/` — JWT validation, user lookup/creation, session generation via generateLink+verifyOtp | ✅ Done |
| Types | `AuthBridgeClaims`, `AuthBridgeResult` in `types.ts`; `bridge` namespace in backend interface | ✅ Done |
| Backend (both) | `bridge.validate()` + `bridge.completeRegistration()` — Supabase calls Edge Function, local simulates without signature verification | ✅ Done |
| Auth Bridge Page | `AuthBridgePage.vue` at `/auth/bridge?token=` — loading, onboarding (username), error states | ✅ Done |
| Admin UI | Signing key field with Generate button (conditional on auth_bridge mode); renamed oauth_redirect → auth_bridge labels | ✅ Done |
| Docs | INTEGRATIONS.md auth bridge section with JWT format, redirect URL, Node.js example | ✅ Done |

**Key technical decisions:**
- Edge Function (first in project) for server-side JWT validation — signing key never reaches browser
- Session generation: admin generateLink + verifyOtp pattern (produces real Supabase refresh tokens)
- New user onboarding: username-only (minimal friction; avatar set later in Settings)
- Email conflict: error + guidance to log in normally and connect from Settings (prevents account takeover)
- Separate `bridge` namespace vs extending `connect()` — different UX flows (external→Protosphere vs user-initiated)

---

### M21 — Message Retention Policy ✅

**Goal:** Ephemeral messaging — channel messages expire after 3 days, DM messages after 6 months. Forum posts are permanent and exempt. Users are made aware of these rules.

| Ticket | Title | Priority | Status |
|--------|-------|----------|--------|
| PTSPH-180 | Message expiry schema + GH Actions cleanup | High | ✅ Done |
| PTSPH-181 | Filter expired messages from all queries | High | ✅ Done |
| PTSPH-182 | Forum post exemption | High | ✅ Done |
| PTSPH-183 | Message expiry UI indicator | Medium | ✅ Done |

**Migrations:** `039_message_expiry.sql` — applied staging + production

---

### M22 — Forum Foundation & Meta Posts ✅

**Goal:** Replace the existing thread system with a first-class forum. Any message can be promoted to a permanent forum post. Forum posts appear in a dedicated section in the space sidebar. First post type: Meta (classic forum layout + voting + meta points).

**Replaces:** `ThreadPanel.vue`, `useThreads.ts`, `parent_message_id` thread channels — removed.

| Ticket | Title | Priority | Status |
|--------|-------|----------|--------|
| PTSPH-184 | Forum data model migration | High | ✅ Done |
| PTSPH-185 | Forum comments + voting schema | High | ✅ Done |
| PTSPH-186 | Meta points system | Medium | ✅ Done |
| PTSPH-187 | Backend: forum namespace | High | ✅ Done |
| PTSPH-188 | Remove old thread system | Medium | ✅ Done |
| PTSPH-189 | Forum section in space sidebar | High | ✅ Done |
| PTSPH-190 | Mark as forum post action + dialog | High | ✅ Done |
| PTSPH-191 | Meta post type UI | High | ✅ Done |

**Migrations:** `040_forum_foundation.sql`, `041_forum_comments_votes.sql`, `042_meta_points.sql` — applied staging

---

### M23 — Block Editor (Forum Pages + Profile Pages) ✅

**Goal:** A hybrid visual block editor with a CSS-override escape hatch. Used for both collaborative forum Page posts and personal user profile pages. Output is sanitized HTML/CSS (no JS). Replaces the TipTap-based PageEditor.

**Editor model:** `{ blocks: Block[], customCss: string, lockedHeroStyle? }` stored as JSONB. Block types: Hero (locked), Text (pinned variant), Image, Columns, Callout, Divider, Link card. Collaboration is sequential (last-write-wins).

| Ticket | Title | Priority | Status | Description |
|--------|-------|----------|--------|-------------|
| PTSPH-192 | Block data model + BlockRenderer | High | ✅ Done | `PageContent` + `Block` types in `types.ts`; `BlockRenderer.vue` with variant-aware pinned text block styling; `TextBlock._pinned`, `_variant`, `lockedHeroStyle` on `PageContent` |
| PTSPH-193 | BlockEditor core + basic blocks | High | ✅ Done | `BlockEditor.vue` — block list with add/move/delete; block type picker; inline editing for Hero (locked), Text, Divider, Image; CSS override panel; preview tab |
| PTSPH-194 | Advanced blocks + CSS override panel | Medium | ✅ Done | Columns (2/3 col), Callout (info/warning/success), Link card; global "Custom CSS" textarea; live preview pane |
| PTSPH-195 | Forum page integration | High | ✅ Done | `BlockEditor.vue` in `ForumPostView.vue`; locked hero (non-removable title block, editable title/bg/alignment); pinned source message block (quote variant, auto-seeded); `ForumCommentsPanel.vue` in AppShell right sidebar; comments metric button toggles sidebar; `updatePageContent` accepts optional `title` |
| PTSPH-196 | User profile pages | High | ✅ Done | Migration `046_profile_page.sql`; `/u/:username` route + `UserProfilePage.vue` (edit + view modes); `profiles.updatePage()` in both backends; UserProfileModal links to profile page |

**Migrations:** `043_forum_page_content.sql` (existing — `content JSONB` on forum_posts already done)

---

### M25 — Granular Permissions Management ✅

**Goal:** Allow space owners and admins to configure exactly which permissions each custom role has via a visual permission editor in Space Settings → Roles, and define per-channel overrides. Replaces implicit trust in the legacy 4-tier role string.

| Ticket | Title | Priority | Status | Description |
|--------|-------|----------|--------|-------------|
| PTSPH-201 | Permission editor UI | High | ✅ Done | `ServerSettingsPage` Roles tab: grouped permission checkboxes (Space Management, Channels, Messages, Moderation, Profile, Advanced); toggle per-bit; save via `updateRole(id, { permissions })`. Already existed prior to this milestone. |
| PTSPH-202 | Channel-level permission overrides | Medium | ✅ Done | `ChannelPermissionsPanel.vue` — per-role allow/deny/inherit cycle for channel-relevant perms; integrated into `EditChannelDialog` as "Permissions" tab; saves via `backend.roles.setChannelOverride()`; audit log on save/remove |
| PTSPH-203 | Community-level admin roles | Medium | ✅ Done | `CommunitySidebar.isAnyAdminOrOwner` now checks custom role ADMINISTRATOR bit via `rolesStore.getUserRoles()` + `hasPermission()`, in addition to legacy `role === 'admin'` fallback |
| PTSPH-204 | Permission audit log entries | Low | ✅ Done | New `AuditLogAction` types: `role.permissions_changed`, `channel_override.changed`, `channel_override.removed`; `useRoles.updateRole()` detects permission changes and logs specific action; `AuditLogViewer` renders new actions |

**No new migration needed** — `channel_role_overrides` table already exists (migration 007).

---

### M24 — Onboarding Tour ✅

**Goal:** After account creation, walk new users through the platform's unique rules (message expiry, forum system) and help them customize their profile before they engage with the community.

| Ticket | Title | Priority | Status | Description |
|--------|-------|----------|--------|-------------|
| PTSPH-197 | Tour component system | Medium | ✅ Done | `OnboardingTour.vue` — 4-step modal with progress bar + dots; "Next" / "Skip" / "Get started" controls; triggered once from AppShell on profile load when `!onboarding_complete`; calls `profiles.completeOnboarding()` on finish/skip |
| PTSPH-198 | Message rules step | High | ✅ Done | Step 2 — three info cards: channel TTL (3 days), DM TTL (6 months), forum posts permanent |
| PTSPH-199 | Platform tour steps | Medium | ✅ Done | Step 3 — three info cards: spaces sidebar, forum section, DMs |
| PTSPH-200 | Profile setup step | Medium | ✅ Done | Step 4 — display name + bio fields; "Add more in Settings" link navigates to /settings and finishes tour |

**Migration:** `047_onboarding_complete.sql` — `onboarding_complete boolean DEFAULT false` on profiles

---

### M20 — Performance, Notifications & Admin Insights ✅

| Ticket | Title | Priority | Status | Description |
|--------|-------|----------|--------|-------------|
| PTSPH-172 | Message pagination | High | ✅ Done | Cursor-based "load more"; `messages.list(channelId, before?, limit?)` in both backends; `hasMore`/`oldestCursor` in messagesStore; "Load earlier messages" button in ServerPage |
| PTSPH-173 | File/image attachment upload | High | ✅ Done | Paperclip button in input bar; Supabase Storage `attachments` bucket; `messages.upload()` in both backends; pending attachments preview strip |
| PTSPH-174 | DM notification preferences | Medium | ✅ Done | `dm_notification_preferences` table (migration 032); `dm_notification_preferences` backend namespace; mute toggle bell icon in DMPage conversation header |
| PTSPH-175 | Server-side full-text search | High | ✅ Done | `search_tsv` generated column + GIN index (migration 033); `messages.search()` backend method; dual-mode `useMessageSearch` (server `Ref<string>` / client getter overloads) |
| PTSPH-176 | Admin dashboard overview | Medium | ✅ Done | `AdminDashboardPage.vue` at `/admin`; 2×2 stat cards (members/pending/reports/spaces); `useAdminStats.ts`; Dashboard link in CommunitySidebar |
| PTSPH-177 | Attachment rendering | High | ✅ Done | `MessageAttachments.vue` component; inline image preview + file chip with download; used in ServerPage message list |
| PTSPH-178 | Unread respects notification prefs | Medium | ✅ Done | `useUnread.refreshUnread` skips `level=none` channels; `useDmUnread.refreshDmUnread` skips muted DM groups |
| PTSPH-179 | Pinned messages panel extraction | Medium | ✅ Done | Extract inline pinned panel from ServerPage into `PinnedMessagesPanel.vue`; same props/emit pattern as EventsPanel |

**Migrations:**
- `022_message_pagination_index.sql` — ✅ done — index on `messages(channel_id, created_at DESC)`
- `023_fix_rls_bugs.sql` — ✅ done — fix `servers_update` infinite recursion (42P17)
- `024_fix_dm_and_community.sql` — ✅ done — DM group auto-join trigger (42501) + `community_settings` singleton index (PGRST116)
- `025_fix_community_settings_update_rls.sql` — ✅ done — allow setup wizard to update community_settings before roles assigned
- `026_fix_community_settings_with_check.sql` — ✅ done — WITH CHECK (true) to allow wizard setting setup_complete=true
- `027_dm_reply_to_id.sql` — ✅ done — add reply_to_id to direct_messages (PGRST204)
- `028_storage_avatars_bucket.sql` — ✅ done — avatars bucket + RLS policies (400 on upload)
- `029_community_settings_anon_select.sql` — ✅ done — allow anon role to read community_settings (landing page 406)
- `030_fix_channel_categories_rls.sql` — ✅ done — channel_categories RLS security fix (emergency fix)
- `031_message_attachments.sql` — ✅ done — `message_attachments` table + `attachments` Storage bucket + RLS
- `032_dm_notification_prefs.sql` — ✅ done — `dm_notification_preferences` table + RLS
- `033_message_fulltext_search.sql` — ✅ done — `search_tsv` generated column + GIN index on `messages`

**Implementation order:** ~~PTSPH-179~~ ~~PTSPH-172~~ ~~PTSPH-173+177~~ ~~PTSPH-174+178~~ ~~PTSPH-175~~ ~~PTSPH-176~~

---

### M16 — UI Redesign ✅

| Ticket | Title | Status | Description |
|--------|-------|--------|-------------|
| PTSPH-147 | Horizontal community top bar | ✅ Done | Redesign `CommunitySidebar.vue` from vertical w-60 column to full-width h-12 top bar; restructure `AppShell.vue` to flex-col; polls icon moves left of input, emoji moves right |
| PTSPH-148 | Skeleton loaders | ✅ Done | `SkeletonLoader.vue` — animated pulse skeleton for message list, channel sidebar, DM list, member list |
| PTSPH-149 | Empty state components | ✅ Done | `EmptyState.vue` — friendly empty states with icon, title, description, optional action button |
| PTSPH-150 | Sidebar collapse toggle | ✅ Done | Toggle buttons on channel sidebar and member sidebar in `AppShell.vue`; `ui.toggleChannelSidebar()` / `toggleMemberSidebar()` actions added to ui store |
| PTSPH-151 | Right-sidebar panel refactor | ✅ Done | `useSidebarPanel.ts` composable — `openPanel(type)`, `openThread(channel)`, `closePanel()`, `closeOnChannelChange()` |
| PTSPH-152 | Mobile responsive layout | ✅ Done | `AppShell.vue` — sidebars hidden on mobile (`hidden md:flex`), hamburger button in top bar, overlay mobile sidebar |

### M17 — Admin Setup & Auth Hardening ✅

| Ticket | Title | Status | Description |
|--------|-------|--------|-------------|
| PTSPH-153 | Password reset completion | ✅ Done | `ResetPasswordPage.vue` at `/reset-password`; parses URL hash `type=recovery`; calls `supabase.auth.updateUser({ password })`; Supabase `resetPasswordForEmail` now redirects to `/reset-password` |
| PTSPH-154 | Email verification handler | ✅ Done | `ConfirmEmailPage.vue` at `/confirm-email`; handles `signup` and `email_change` URL hash params; checks session after Supabase auto-handles token |
| PTSPH-155 | First-user admin bootstrap | ✅ Done | Migration `020` — `bootstrap_first_user()` trigger: auto-seeds `community_settings` + assigns Owner role on first profile insert; `scripts/seed-admin.ts` for prod; `setup_complete` flag added in `021` |
| PTSPH-156 | Registration mode enforcement | ✅ Done | Gate `RegisterPage.vue`: `invite_only` → require invite token, `closed` → block, `approval` → queue with pending status |
| PTSPH-157 | Registration approval queue | ✅ Done | `AdminApprovalsPage.vue` at `/admin/approvals`; `profiles.listPending()`, `profiles.approve()`, `profiles.reject()` in both backends; `account_status` column in migration `020` |
| PTSPH-158 | Community invite system | ✅ Done | `community_invites` table (migration `020`); `community_invites` namespace in both backends; `JoinCommunityPage.vue` at `/join/:token`; `use_community_invite` Supabase RPC |
| PTSPH-159 | Community setup wizard | ✅ Done | First-login modal for bootstrapped admin; `setup_complete` flag in `community_settings` (migration `021`) |
| PTSPH-160 | Session hardening | ✅ Done | BroadcastChannel tab sync; session-expired modal; "Sign out everywhere" in SettingsPage; `auth.logoutGlobal()` with `scope: 'global'` |

### M18 — Deployment & Production Readiness ✅

| Ticket | Title | Status | Description |
|--------|-------|--------|-------------|
| PTSPH-161 | Error boundary + error pages | ✅ Done | `NotFoundPage.vue` at `/404` + catch-all; `ErrorPage.vue`; global `app.config.errorHandler` in `main.ts` |
| PTSPH-162 | SPA deployment configs | ✅ Done | `dist/_redirects` (Netlify), `vercel.json` (Vercel) |
| PTSPH-163 | Runtime environment validation | ✅ Done | `main.ts` validates `VITE_SUPABASE_URL` on boot; renders human-readable error screen if malformed |
| PTSPH-164 | Community branding upload | ✅ Done | Branding section in `CommunitySettingsPage.vue`: logo URL + banner URL with live preview |
| PTSPH-165 | Security hardening | ✅ Done | CSP + X-Frame-Options + X-Content-Type-Options meta tags in `index.html` |
| PTSPH-166 | Performance optimization | ✅ Done | Route-level code splitting via dynamic imports (all 16 pages); `defineAsyncComponent` for ThreadPanel, EventsPanel, CreatePollDialog, ReportDialog in ServerPage; EmojiPicker data already lazy-loaded internally |

### M19 — Profile & Social Features ✅

| Ticket | Title | Status | Description |
|--------|-------|--------|-------------|
| PTSPH-167 | Rich user profiles | ✅ Done | `pronouns`, `website`, `location`, `display_banner_url` added to `Profile` type + migration `020`; `account_status` field |
| PTSPH-168 | User profile modal | ✅ Done | `UserProfileModal.vue` — avatar, banner gradient, display name, status text, bio, join date; triggered on avatar click |
| PTSPH-169 | Member directory | ✅ Done | `MemberDirectoryPage.vue` at `/community/members`; searchable list of all community members across all spaces |
| PTSPH-170 | Custom status text | ✅ Done | `profiles.status_text` already exists in DB and is shown in AppShell user bar tooltip + UserProfileModal |
| PTSPH-171 | Notification preferences | ✅ Done | Backend + types complete; `useNotificationPreferences.ts` composable; bell icon + popover in ServerPage channel list (both uncategorized and categorized blocks) |

---

### M11 — Roles & Permissions Engine ✅

**Goal:** Replace hardcoded `owner > admin > moderator > member` with flexible custom roles + permission bitfields.

| Ticket | Title | Status | Description |
|--------|-------|--------|-------------|
| PTSPH-100 | Permission bitfield library | ✅ Done | `src/lib/permissions.ts`: Permission constants, `hasPermission()`, `computePermissions()`, preset templates |
| PTSPH-101 | Missing channel_categories migration | ✅ Done | `006_channel_categories.sql` |
| PTSPH-102 | Roles schema migration | ✅ Done | `007_roles_permissions.sql`: `roles`, `user_roles`, `channel_role_overrides` + data migration |
| PTSPH-103 | Backend interface: roles | ✅ Done | `roles` namespace in both `local.ts` and `supabase-backend.ts` |
| PTSPH-104 | Roles store & composables | ✅ Done | `stores/roles.ts`, `useRoles.ts`, `usePermissions.ts` |
| PTSPH-105 | Migrate UI permission checks | ✅ Done | All `myRole ===` patterns replaced with `can(Permission.X)` |
| PTSPH-106 | Role management UI | ✅ Done | Roles tab in space settings, color picker, drag-to-reorder |
| PTSPH-107 | RLS policies for permissions | ✅ Done | `008_rls_roles.sql` |

### M12 — Spaces & Community Identity ✅

**Goal:** Reframe app as single community with spaces. Add branding, visibility controls, onboarding.

| Ticket | Title | Status | Description |
|--------|-------|--------|-------------|
| PTSPH-110 | Community settings entity | ✅ Done | `community_settings` table, `useCommunity.ts`, `stores/community.ts` |
| PTSPH-111 | Server → Space rename (UI) | ✅ Done | UI labels updated throughout |
| PTSPH-112 | Space visibility & types | ✅ Done | `visibility` + `space_type` columns on servers |
| PTSPH-113 | Community sidebar redesign | ✅ Done | `CommunitySidebar.vue` replaces old icon sidebar |
| PTSPH-114 | Community admin panel | ✅ Done | `CommunitySettingsPage.vue` at `/admin/community` |
| PTSPH-115 | Onboarding flow | ✅ Done | `LandingPage.vue`, welcome screen, registration approval support |
| PTSPH-116 | Space access control | ✅ Done | Visibility + join gating by role |

### M13 — Moderation & Safety ✅

**Goal:** Audit logging, reporting, mod queue, mutes, auto-moderation.

| Ticket | Title | Status | Description |
|--------|-------|--------|-------------|
| PTSPH-120 | Audit log infrastructure | ✅ Done | `audit_log` table, `auditLog.ts` helper, backend namespace |
| PTSPH-121 | Wire moderation to audit log | ✅ Done | kick/ban/unban/role-change/channel-CRUD/message-delete emit audit entries |
| PTSPH-122 | Audit log viewer | ✅ Done | `AuditLogViewer.vue` in space settings (Audit Log tab) |
| PTSPH-123 | Report system | ✅ Done | `reports` table, `ReportDialog.vue`, "Report" in context menus |
| PTSPH-124 | Mod queue | ✅ Done | `ModQueuePage.vue` at `/admin/modqueue` |
| PTSPH-125 | Mute system | ✅ Done | `mutes` table, `useMutes.ts`, mute check on send, "Mute" in context menu |
| PTSPH-126 | Auto-moderation | ✅ Done | `automod_rules` table, `automod.ts`: word filter + spam detection, config in settings |

### M14 — Engagement Features ✅

**Goal:** Threads, polls, events, announcement spaces.

| Ticket | Title | Status | Description |
|--------|-------|--------|-------------|
| PTSPH-130 | Thread data model & backend | ✅ Done | `parent_message_id` + `parent_channel_id` on channels; `threads` namespace |
| PTSPH-131 | Thread UI | ✅ Done | "Create Thread" on messages, `ThreadPanel.vue` in members sidebar |
| PTSPH-132 | Poll data model & backend | ✅ Done | `polls`, `poll_options`, `poll_votes` tables; `polls` namespace |
| PTSPH-133 | Poll UI | ✅ Done | `CreatePollDialog.vue`, `PollCard.vue`, polls panel in sidebar |
| PTSPH-134 | Announcement spaces | ✅ Done | `space_type === 'announcement'`: `canPostInChannel` guard on `MANAGE_MESSAGES` |
| PTSPH-135 | Events system | ✅ Done | `events` + `event_rsvps` tables; `EventsPanel.vue` with RSVP buttons |

### M15 — Supabase Real-time & Integration ✅

**Goal:** Complete Supabase backend, real-time across clients, production-ready.

| Ticket | Title | Status | Description |
|--------|-------|--------|-------------|
| PTSPH-140 | Supabase migration validation | ✅ Done | Migrations 001–017 reviewed; 018 adds missing coverage |
| PTSPH-141 | RLS policies for all new tables | ✅ Done | 018_rls_m15.sql: mutes UPDATE, poll_options/votes member-scoped, event_rsvps member-scoped, supabase_realtime publication |
| PTSPH-142 | Supabase backend: new namespaces | ✅ Done | All namespaces implemented in supabase-backend.ts across M11–M14 |
| PTSPH-143 | Real-time messages | ✅ Done | useRealtime.ts: postgres_changes INSERT/UPDATE/DELETE subscriptions; channel-scoped; deduped |
| PTSPH-144 | Real-time presence | ✅ Done | stores/presence.ts Pinia store; Realtime Presence channel per server; usePresence.ts calls trackPresenceStatus; member list uses live statuses |
| PTSPH-145 | Real-time typing | ✅ Done | Realtime Broadcast per channel; broadcastTyping/broadcastStopTyping; displayTypingUsers computed switches by mode |
| PTSPH-146 | End-to-end testing | ✅ Done | Manual testing checklist: db reset, RLS verification, 2-tab realtime validation |

---

## Milestone Dependencies

```
M11 (Roles & Permissions) ──┐
                             ├─→ M13 (Moderation) ──┐
M12 (Spaces & Community) ───┤                       ├─→ M15 (Supabase & Real-time) ──→ M16 (UI Redesign) ──→ M17 (Auth) ──→ M18 (Deploy) ──→ M19 (Social) ──→ M20 (Perf & Notifications)
                             └─→ M14 (Engagement) ──┘                                                                                                                        │
                                                                                                                                                                               ↓
                                                                                                                                M21 (Message Retention) ──→ M22 (Forum Foundation) ──→ M23 (Forum Page) ──→ M24 (Onboarding Tour) ──→ M25 (Permissions) ──→ Integrations Framework
```

---

## Completed Milestones

### M15 — Supabase Real-time & Integration (2026-02-28)

| Ticket | Title | Completed |
|--------|-------|-----------|
| PTSPH-140 | Supabase migration validation | 2026-02-28 |
| PTSPH-141 | RLS policies (018_rls_m15.sql) | 2026-02-28 |
| PTSPH-142 | Supabase backend namespaces complete | 2026-02-28 |
| PTSPH-143 | Real-time messages (postgres_changes) | 2026-02-28 |
| PTSPH-144 | Real-time presence (Realtime Presence) | 2026-02-28 |
| PTSPH-145 | Real-time typing (Realtime Broadcast) | 2026-02-28 |
| PTSPH-146 | E2E testing | 2026-02-28 |

### M14 — Engagement Features (2026-02-28)

| Ticket | Title | Completed |
|--------|-------|-----------|
| PTSPH-130 | Thread data model & backend | 2026-02-28 |
| PTSPH-131 | Thread UI (ThreadPanel) | 2026-02-28 |
| PTSPH-132 | Poll data model & backend | 2026-02-28 |
| PTSPH-133 | Poll UI (CreatePollDialog, PollCard, polls sidebar panel) | 2026-02-28 |
| PTSPH-134 | Announcement spaces (canPostInChannel guard) | 2026-02-28 |
| PTSPH-135 | Events system (EventsPanel, RSVP) | 2026-02-28 |

### M13 — Moderation & Safety (2026-02-28)

| Ticket | Title | Completed |
|--------|-------|-----------|
| PTSPH-120 | Audit log infrastructure | 2026-02-28 |
| PTSPH-121 | Wire moderation to audit log | 2026-02-28 |
| PTSPH-122 | Audit log viewer | 2026-02-28 |
| PTSPH-123 | Report system | 2026-02-28 |
| PTSPH-124 | Mod queue page | 2026-02-28 |
| PTSPH-125 | Mute system | 2026-02-28 |
| PTSPH-126 | Auto-moderation | 2026-02-28 |

### M12 — Spaces & Community Identity (2026-02-28)

| Ticket | Title | Completed |
|--------|-------|-----------|
| PTSPH-110 | Community settings entity | 2026-02-28 |
| PTSPH-111 | Server → Space rename (UI) | 2026-02-28 |
| PTSPH-112 | Space visibility & types | 2026-02-28 |
| PTSPH-113 | Community sidebar redesign | 2026-02-28 |
| PTSPH-114 | Community admin panel | 2026-02-28 |
| PTSPH-115 | Onboarding flow | 2026-02-28 |
| PTSPH-116 | Space access control | 2026-02-28 |

### M11 — Roles & Permissions Engine (2026-02-28)

| Ticket | Title | Completed |
|--------|-------|-----------|
| PTSPH-100 | Permission bitfield library | 2026-02-28 |
| PTSPH-101 | Missing channel_categories migration | 2026-02-28 |
| PTSPH-102 | Roles schema migration | 2026-02-28 |
| PTSPH-103 | Backend interface: roles | 2026-02-28 |
| PTSPH-104 | Roles store & composables | 2026-02-28 |
| PTSPH-105 | Migrate UI permission checks | 2026-02-28 |
| PTSPH-106 | Role management UI | 2026-02-28 |
| PTSPH-107 | RLS policies for permissions | 2026-02-28 |

### M10 — Feature Polish & Extension

| Ticket | Title | Completed |
|--------|-------|-----------|
| PTSPH-043 | Local Supabase dev setup | 2026-02-22 |
| PTSPH-044 | Fix join server dialog stuck state | 2026-02-22 |
| PTSPH-045 | Fix signup redirect + username passthrough | 2026-02-22 |
| PTSPH-046 | Fix server creation (auto-join owner + default channel) | 2026-02-22 |
| PTSPH-047 | Fix DM members RLS recursion | 2026-02-22 |

### M9.5 — Feature Polish & Context Menus

| Ticket | Title | Completed |
|--------|-------|-----------|
| PTSPH-035 | Toast notification system | 2026-02-21 |
| PTSPH-036 | Context menu system (messages, members, channels, server icons, DMs) | 2026-02-21 |
| PTSPH-037 | Message markdown rendering (bold, italic, code, strikethrough, links) | 2026-02-21 |
| PTSPH-038 | Member list sorting by role + status with group headers | 2026-02-21 |
| PTSPH-039 | Category collapse persistence (localStorage) | 2026-02-21 |
| PTSPH-040 | Channel description in header with hover tooltip | 2026-02-21 |
| PTSPH-041 | Unread improvements (DM badges, tab title, reply-as-mention) | 2026-02-21 |
| PTSPH-042 | Message search with highlight and scroll-to-message | 2026-02-21 |

### M9 — Moderation & Roles

| Ticket | Title | Completed |
|--------|-------|-----------|
| PTSPH-029 | Role-based permissions (owner/admin/moderator/member) | 2026-02-20 |
| PTSPH-030 | Member profile modal with role management | 2026-02-20 |
| PTSPH-031 | Kick & ban system with ban list in server settings | 2026-02-20 |

### M8 — Channel Polish

| Ticket | Title | Completed |
|--------|-------|-----------|
| PTSPH-026 | Channel categories (collapsible with animated chevrons) | 2026-02-20 |
| PTSPH-027 | Drag-and-drop channel reordering within categories | 2026-02-20 |
| PTSPH-028 | Slowmode enforcement with countdown timer | 2026-02-20 |

### M7 — Reactions & Pinning

| Ticket | Title | Completed |
|--------|-------|-----------|
| PTSPH-024 | Emoji reactions (quick picker, pill counts, toggle) | 2026-02-20 |
| PTSPH-025 | Pin messages (pin/unpin hover action, pinned panel in header) | 2026-02-20 |

### M6 — Mentions & Notifications

| Ticket | Title | Completed |
|--------|-------|-----------|
| PTSPH-021 | @mention parsing (renderWithMentions, HTML-safe, highlight self vs others) | 2026-02-20 |
| PTSPH-022 | Mention badge on server icon (red count badge, clears on open) | 2026-02-20 |
| PTSPH-023 | Browser notifications (Notification API, fires on @mention when unfocused) | 2026-02-20 |

### M5 — Direct Messages

| Ticket | Title | Completed |
|--------|-------|-----------|
| PTSPH-018 | DM backend (groups, messages, profiles.search — local + supabase) | 2026-02-20 |
| PTSPH-019 | DM conversation list (sidebar, new DM dialog with user search) | 2026-02-20 |
| PTSPH-020 | DM message view (full chat UI, edit/delete, other user profile panel) | 2026-02-20 |

### M4 — Presence, Typing & Unread

| Ticket | Title | Completed |
|--------|-------|-----------|
| PTSPH-015 | User presence (online/idle/offline, auto-idle, tab-close offline) | 2026-02-20 |
| PTSPH-016 | Typing indicators (cross-tab via localStorage StorageEvent) | 2026-02-20 |
| PTSPH-017 | Unread channel indicators (dot badge, mark-as-read on focus) | 2026-02-20 |

### M3 — Real-time Messaging

| Ticket | Title | Completed |
|--------|-------|-----------|
| PTSPH-012 | Message input + display (grouping, timestamps, auto-scroll) | 2026-02-20 |
| PTSPH-013 | Message editing/deletion (inline edit, owner moderation) | 2026-02-20 |
| PTSPH-014 | Reply system (reply bar, quoted preview, reply_to_id persisted) | 2026-02-20 |

### M2 — Server & Channel Management

| Ticket | Title | Completed |
|--------|-------|-----------|
| PTSPH-008 | Server CRUD (create/edit/delete, sidebar, settings) | 2026-02-20 |
| PTSPH-009 | Channel CRUD (create/delete, sidebar list, navigation) | 2026-02-20 |
| PTSPH-010 | Member system (join/leave, member list, roles) | 2026-02-20 |
| PTSPH-011 | Backend adapter extensions (servers, channels, members) | 2026-02-20 |

### M1 — Project Scaffold & Auth

| Ticket | Title | Completed |
|--------|-------|-----------|
| INIT-001 | ProtoGear Agent Framework | 2026-02-20 |
| INIT-002 | Architecture docs | 2026-02-20 |
| INIT-003 | Git repository | 2026-02-20 |
| PTSPH-001 | Project scaffold | 2026-02-20 |
| PTSPH-002 | Database schema & RLS policies | 2026-02-20 |
| PTSPH-003 | Auth flow (login, register, OAuth, route guards) | 2026-02-20 |
| PTSPH-004 | Profile system (composable, editor, avatar, presence) | 2026-02-20 |
| PTSPH-005 | Backend adapter layer (local + supabase) | 2026-02-20 |
| PTSPH-006 | UI polish (AppShell, DM home, local mode indicators) | 2026-02-20 |
| PTSPH-007 | Future ticket planning | 2026-02-20 |

## Key Files

```
src/lib/backend/
  types.ts              — AuthUser, AuthSession, Backend interface
  index.ts              — auto-detect mode, export singleton
  local.ts              — localStorage implementation
  supabase-backend.ts   — wraps Supabase client

src/composables/
  useAuth.ts            — login, register, OAuth, logout, password reset
  useProfile.ts         — fetch, update, avatar upload
  useServers.ts         — CRUD, join/leave, invite codes
  useChannels.ts        — CRUD, list by server
  useMembers.ts         — list, role updates
  useMessages.ts        — fetch, send, edit, delete, pin, unpin, fetchPinned
  useReactions.ts       — fetchReactionsForChannel, toggleReaction
  usePresence.ts        — online/idle/offline lifecycle
  useTyping.ts          — cross-tab typing state via StorageEvent
  useUnread.ts          — unread tracking, mark-as-read
  useDMs.ts             — DM groups, messages, user search
  useDmUnread.ts        — DM unread tracking (localStorage-based)
  useMessageSearch.ts   — dual-mode: server-side (Ref<string>) or client-side (getter)
  useCategories.ts      — channel category CRUD
  useRealtime.ts        — Supabase Realtime subscriptions (messages, DMs, presence, typing)
  useRoles.ts           — role CRUD, user role assignments
  usePermissions.ts     — can(bit) / check(bit) per space/channel
  useCommunity.ts       — community settings CRUD
  useMutes.ts           — mute/unmute with audit log
  usePolls.ts           — poll CRUD + voting
  useEvents.ts          — events CRUD + RSVP
  useForumPosts.ts      — forum post CRUD, promote message to forum post
  useForumComments.ts   — comment CRUD + voting
  useIntegrations.ts    — admin integration management
  useUserIntegrations.ts — user connect/disconnect/sync, TTL refresh
  useSpaceRequirements.ts — per-space integration requirement banners
  useSidebarPanel.ts    — openPanel / openThread / closeOnChannelChange
  useSessionSync.ts     — BroadcastChannel tab sync for logout/login
  useAdminStats.ts      — member/pending/reports/spaces counts for dashboard
  useNotificationPreferences.ts — per-channel notification level
  useDmNotificationPreferences.ts — DM mute toggle

src/stores/
  auth.ts               — user, session, isAuthenticated (backend-agnostic types)
  servers.ts, channels.ts, messages.ts, dms.ts, ui.ts, reactions.ts, mentions.ts
  categories.ts, toast.ts, contextMenu.ts, roles.ts, community.ts, presence.ts
  polls.ts, events.ts, reports.ts, dmTabs.ts

src/pages/
  LoginPage.vue, RegisterPage.vue, DMPage.vue, SettingsPage.vue
  ServerPage.vue, ServerSettingsPage.vue, InvitePage.vue, LandingPage.vue
  CommunitySettingsPage.vue, ModQueuePage.vue, AdminApprovalsPage.vue
  AdminDashboardPage.vue, AdminIntegrationsPage.vue
  ResetPasswordPage.vue, ConfirmEmailPage.vue, AuthBridgePage.vue
  JoinCommunityPage.vue, MemberDirectoryPage.vue, UserProfilePage.vue
  NotFoundPage.vue, ErrorPage.vue

src/components/
  layout/AppShell.vue   — master layout with collapsible sidebars, mobile overlay
  layout/CommunitySidebar.vue — h-12 top bar: community identity + space nav + DM tabs
  forum/BlockEditor.vue — visual block editor (Hero, Text, Image, Columns, Callout, Divider, LinkCard)
  forum/BlockRenderer.vue — read-only block renderer with variant support
  forum/ForumCommentsPanel.vue — self-contained sidebar comments (load/post/vote/react)
  chat/MessageAttachments.vue — inline image + file chip with download
  integrations/         — integration admin + user settings sub-components
  ui/SkeletonLoader.vue, EmptyState.vue, ContextMenu.vue, ToastContainer.vue

src/lib/
  supabase.ts           — conditional client with hybrid localStorage + cookie storage
  types.ts              — all TypeScript types matching DB schema
  permissions.ts        — Permission bitfield constants, hasPermission(), computePermissions()
  automod.ts            — pure checkAutomod() engine (word/link/caps/spam filters)
  unread.ts             — isChannelUnread() pure domain function (used by useUnread + useDmUnread)
  messageSearch.ts      — messageMatchesQuery() pure function
  roles.ts              — roleUpdateAuditAction() pure function
  typing.ts             — TYPING_EXPIRE_MS / STOP_AFTER_MS protocol constants
  formatters.ts         — formatTime/Date/DateTime/Short/Full, escapeHtml, isExpiringSoon
  mentions.ts           — renderMessage(), extractMentionedUsernames()

src/test/lib/           — domain layer unit tests (126 tests, ~95% coverage on tested files)
docs/DDD_CONVENTIONS.md — layer map, DDD pattern reference, migration history

supabase/migrations/    — 001–053
supabase/functions/
  auth-bridge/          — Edge Function: JWT validation, user lookup/creation, session generation
```

## Recent Updates

- 2026-11-17: **PTSPH-206 — re-assessment + hardening pass (not deployed).** Found that production very likely still serves a pre-054 client (054's client half never reached `main`), which breaks integrations for non-owners — promote `development` → `main`. CI type-check fixed (was checking zero files). Rendering of user content hardened and covered by structural tests plus a real-browser check. Migration 055 tightens several RLS policies to match the features they serve and enforces integration field visibility server-side ("Only me" fields had been visible to profile viewers); validated against the local stack with a negative control. Integration sync no longer runs for other users' rows on profile view and only targets https. User-initiated sign-out now fully resets client state. New `docs/ROADMAP.md` (server-side enforcement → realtime/unread → backend decomposition → identity-provider model).

- 2026-08-04: Cross-platform auth review found and fixed a live vulnerability, and corrected the architectural plan from 2026-06-04/05. (1) `integrations` RLS was row-level only — `signing_key`/`api_key` were readable by any authenticated client; migration 054 restricts base-table SELECT to the community owner and adds `get_connectable_integrations()` (`SECURITY DEFINER`, safe columns only) for member-facing reads (`syncData`, `getPublicUserData`, new `backend.integrations.listConnectable()`); `protocode-learn`'s exposed `signing_key` nulled. Applied to staging + production. (2) `syncData` no longer sends `?external_user_id=` — the learn platform's `protosphere-user-data` endpoint trusted it unconditionally, letting any Protosphere user read another learn user's data by substituting a UUID; fixed server-side on the learn platform (`protosphere_user_map`, PR merged). (3) Documented `protosphere-sso-exchange` as the actual working cross-platform login mechanism (previously undocumented here) and marked `auth_bridge` deprecated/unreachable — see the Auth Bridge section above.
- 2026-06-02: TDD/DDD foundation established. 226 tests, all green. (1) Vitest coverage config with per-file thresholds on domain layer (90–95%); `test:unit` / `test:watch` scripts. (2) 126 new tests in `src/test/lib/` covering automod, permissions, formatters, mentions, unread, messageSearch, roles, and the local backend (contract test). (3) 5 domain function extractions: `resolveEffectivePermissions`, `isChannelUnread`, `messageMatchesQuery`, `roleUpdateAuditAction`, typing constants — composables now delegate domain logic to `lib/`. (4) Bug: single_use community invites now set `max_uses=1` on create so `validate()` returns null after use. (5) `docs/DDD_CONVENTIONS.md` layer map and migration reference. (6) Pre-existing test failures fixed: stale CommunitySidebar Members-link assertion, SettingsPage missing integration mocks, `supabase.ts` null-safety on `window.location?.hostname`.

- 2026-04-10: DM tabs + split view (PTSPH-205). Individual conversation tabs in the global top bar (context-aware: spaces view shows spaces nav, DM view shows conversation tabs). Clicking the community identity logo navigates back to spaces when in DM view. Drag a tab onto the DM content area to open a split pane with two conversations side-by-side (`DmConversationPane.vue`). Backend fixes: `listGroups` `.single()` → `.maybeSingle()` (406 on orphaned groups); `getOrCreate` member inserts changed to `upsert/ignoreDuplicates` to avoid 409 from the auto-join trigger (migration 024). Presence overhauled: replaced per-server presence channel with a persistent `presence:community` global channel started in AppShell on login (`startGlobalPresence`); DMPage now reads live status from `presenceStore` instead of the DB snapshot.
- 2026-03-30: M23 complete (PTSPH-192–195). Block editor fully integrated with forum page posts: locked Hero block (editable title 300 char, background image, text alignment), pinned source message block (quote variant, auto-seeded in view + edit mode), ForumCommentsPanel in AppShell right sidebar (self-contained, compact layout for w-60 space), comments metric button in hero toggles sidebar, hero count sourced from panel for live sync. BlockRenderer supports pinned text block variants. AppShell member slot uses overflow-hidden for sticky-footer panels. PTSPH-196 (user profile pages) carried to next session.
- 2026-03-27: M21–M24 planned. Message retention (3-day channel TTL, 6-month DM TTL via pg_cron), Forum system (replaces thread system; Meta + Page post types; TipTap block editor; voting; meta points; collaboration invitations), Onboarding tour (post-signup walkthrough explaining TTL rules, UI tour, profile setup). PTSPH-180–200.
- 2026-03-27: Staging environment set up (`protocode-chat-staging`). CI split: development→staging creds, main→prod creds. OAuth signup fixed (RLS bypass on auth triggers via `SET row_security = off`; missing profiles INSERT policy; PKCE race condition in auth.init). AppShell watches `authStore.user?.id` instead of `onMounted` for OAuth redirect compatibility.
- 2026-03-09: RLS bug fixes. Migration 023: fix `servers_update` infinite recursion (42P17) — replaced self-referencing policy with direct column + `user_has_permission()`. Migration 024: DM group auto-join trigger (42501) — `AFTER INSERT` trigger adds creator to `direct_message_members` before RETURNING evaluates SELECT policy; `community_settings` singleton unique index `((true))` + duplicate row cleanup (PGRST116). Build workflow restored to `push: branches: [main]`. `supabase-backend.ts` defensive fix: `.limit(1)` on `community.get()`.
- 2026-03-10: M20 complete. PTSPH-173+177: file/image attachments — `messages.upload()` in both backends, `MessageAttachments.vue`, paperclip button + pending preview in ServerPage. PTSPH-174+178: DM notification prefs — `dm_notification_preferences` table (032), bell mute toggle in DMPage; `useUnread`/`useDmUnread` skip muted channels/groups. PTSPH-175: server-side FTS — `search_tsv` generated tsvector (033), `messages.search()`, dual-mode `useMessageSearch` overloads. PTSPH-176: admin dashboard — `AdminDashboardPage` at `/admin`, `useAdminStats.ts`, Dashboard link in CommunitySidebar.
- 2026-03-09: M20 started. PTSPH-179: `PinnedMessagesPanel.vue` extracted from ServerPage as standalone component. PTSPH-172: cursor-based message pagination (`before` + `limit` params in both backends, `paginationByChannel` in messagesStore, `fetchOlderMessages` in useMessages, "Load earlier messages" button in ServerPage with scroll-position preservation). Migration 022 committed. GitHub Actions build-dist workflow paused (push trigger → `workflow_dispatch`) while testing hoster build.
- 2026-03-09: M16–M19 gaps closed. PTSPH-164: Branding section in CommunitySettingsPage (logo + banner URL with live preview). PTSPH-171: `useNotificationPreferences.ts` + bell icon/popover in ServerPage channel list. PTSPH-160: `auth.logoutGlobal()` (Supabase `scope: global`) + "Sign out everywhere" in SettingsPage. PTSPH-166: `defineAsyncComponent` for ThreadPanel/EventsPanel/CreatePollDialog/ReportDialog in ServerPage. All M16–M19 tickets now ✅ Done.
- 2026-03-06: M16–M19 milestone planning complete. M16 PTSPH-148–152 (skeletons, empty states, sidebar toggles, panel refactor, mobile), M17 PTSPH-153–160 (auth hardening, registration modes, approvals, community invites), M18 PTSPH-161–166 (error pages, SPA configs, env validation, CSP), M19 PTSPH-167–171 (rich profiles, profile modal, member directory, notification prefs). Migrations 020+021. Both backends updated.
- 2026-03-05: M16 — Horizontal community top bar (PTSPH-147): `CommunitySidebar.vue` redesigned as full-width `h-12` `<header>`; community identity left, scrollable space nav middle, actions right. `AppShell.vue` switched to `flex-col`. Polls icon moved left of input field, emoji picker right. `dev:local` npm script added for localStorage-only development (no Docker required).
- 2026-02-28: Release fixes — ThreadPanel and DMPage now have real-time message subscriptions (startMessages/startDmMessages). DMPage typing wired to Realtime Broadcast in Supabase mode. Migration 019 adds `direct_messages` to supabase_realtime publication.
- 2026-02-28: M11–M15 complete. Roles & permissions, community identity, moderation, engagement features, Supabase real-time across all clients.
- 2026-02-22: Vision pivot — Protosphere becomes single-community platform. M11-M15 planned.
- 2026-02-22: PTSPH-043–047 — M10: local Supabase dev setup, join dialog fix, signup redirect, server creation auto-join + default channel, DM RLS fix.
- 2026-02-21: PTSPH-035–042 — M9.5: toast system, context menus, markdown, member sorting, category persistence, channel descriptions, DM unread, message search.
- 2026-02-20: M1–M9 complete. Full Discord-like feature set in local mode.

---
*Maintained by ProtoGear Agent Framework*
