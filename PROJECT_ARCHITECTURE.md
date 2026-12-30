# Project Architecture — Protosphere Community Platform

> **Authoritative architecture reference** — extracted from `PROJECT_SPECIFICATIONS.md`
> This file supersedes any generic `ARCHITECTURE.md` template.

---

## Vision

The central communication hub for a single online community. Protosphere provides **spaces** (sub-communities) within one shared identity, a **custom role system** with granular permissions, community **branding and onboarding**, robust **moderation tools**, a **first-class forum** with a visual block editor, and **engagement features** (polls, events). Also serves as the **unified identity hub** for all future services (TypeScript course, web games, etc.).

---

## Tech Stack

| Layer | Technology | Rationale |
|-------|-----------|-----------|
| **Frontend** | Vue 3 + TypeScript 5.9 | Preferred stack, shared with TypeScript course |
| **Build** | Vite 7 | Fast dev server, optimized builds |
| **Styling** | Tailwind CSS 4 | `@theme` design tokens, consistent with course |
| **Routing** | Vue Router 4 | SPA with nested layouts |
| **State** | Pinia | Server/channel/message state management |
| **Backend** | Supabase | PostgreSQL + Realtime + Auth + Storage + Edge Functions |
| **Hosting** | netcup (static) | Frontend served as static files |
| **Real-time** | Supabase Realtime | Phoenix/Elixir channels for WebSocket messaging |
| **Auth** | Supabase Auth | Email/password + OAuth (GitHub, Google) |
| **File Storage** | Supabase Storage | User uploads, avatars, attachments |

### Why Supabase

- All-in-one: DB + auth + realtime + storage — no separate services
- PostgreSQL underneath — no vendor lock-in, standard SQL, self-hostable
- Realtime built on Elixir/Phoenix — best-in-class WebSocket infrastructure
- Row Level Security (RLS) — permissions enforced at DB level
- Single auth provider for all services
- Free tier sufficient to start; scale path: Free → Pro ($25/mo) → Self-hosted on netcup VPS

---

## System Architecture

```
┌─────────────────────────────────────────────────┐
│                   netcup                        │
│           Static Frontend (Vue SPA)             │
│         community.domain.com                    │
└──────────────────┬──────────────────────────────┘
                   │ HTTPS
┌──────────────────▼──────────────────────────────┐
│                 Supabase                        │
│  ┌───────────┐ ┌──────────┐ ┌───────────────┐  │
│  │   Auth    │ │ Realtime │ │   Storage      │  │
│  │  (login,  │ │ (Phoenix │ │  (avatars,     │  │
│  │  OAuth,   │ │  channels│ │   attachments) │  │
│  │  sessions)│ │  for WS) │ │               │  │
│  └───────────┘ └──────────┘ └───────────────┘  │
│  ┌───────────────────────┐ ┌─────────────────┐  │
│  │     PostgreSQL        │ │ Edge Functions  │  │
│  │  (all data, RLS       │ │ (webhooks,      │  │
│  │   policies for        │ │  moderation,    │  │
│  │   permissions)        │ │  integrations)  │  │
│  └───────────────────────┘ └─────────────────┘  │
└─────────────────────────────────────────────────┘
```

**Key principle**: The frontend is a static SPA that talks directly to Supabase. No custom backend server. All business logic is enforced via RLS policies and Edge Functions.

---

## Data Model

### Core Tables (existing)

| Table | Purpose | Key Fields |
|-------|---------|------------|
| `profiles` | User profiles (extends `auth.users`) | username, display_name, avatar_url, status, bio |
| `servers` | Spaces (sub-communities) | name, owner_id, visibility, space_type |
| `space_invite_codes` | The invite code of each space, readable by its members | server_id, code |
| `channels` | Text channels within spaces | server_id, name, type, position, is_default, slowmode_seconds, category_id |
| `channel_categories` | Channel grouping | server_id, name, position |
| `messages` | Channel messages | channel_id, author_id, content (markdown), reply_to_id, attachments (JSONB) |
| `members` | Space membership | server_id, user_id, nickname (role column deprecated) |
| `reactions` | Emoji reactions on messages | message_id, user_id, emoji |
| `channel_read_state` | Unread tracking | channel_id, user_id, last_read_at, mention_count |
| `direct_message_groups` | DM conversations | name, is_group |
| `direct_message_members` | DM group membership | dm_group_id, user_id |
| `direct_messages` | DM messages | dm_group_id, author_id, content |
| `bans` | Space bans | server_id, user_id, banned_by, reason |

### Community & Identity Tables (M12)

| Table | Purpose | Key Fields |
|-------|---------|------------|
| `community_settings` | Single-row instance config | name, logo_url, banner_url, registration_mode, rules, welcome_message |

### Roles & Permissions Tables (M11)

| Table | Purpose | Key Fields |
|-------|---------|------------|
| `roles` | Per-space custom roles | server_id, name, color, position, permissions (BIGINT bitfield), is_default, is_system |
| `user_roles` | Many-to-many role assignment | user_id, role_id |
| `channel_role_overrides` | Per-channel permission tweaks | channel_id, role_id, allow, deny |

### Moderation Tables (M13)

| Table | Purpose | Key Fields |
|-------|---------|------------|
| `audit_log` | Immutable action record | server_id, actor_id, action, target_type, target_id, details (JSONB) |
| `reports` | Content reports | reporter_id, reported_type, reported_id, category, status |
| `mutes` | Temporary silencing | server_id, user_id, muted_by, reason, expires_at |
| `automod_rules` | Automated moderation | server_id, rule_type, config (JSONB), action, enabled |

### Engagement Tables (M14)

| Table | Purpose | Key Fields |
|-------|---------|------------|
| `polls` | Polls of a channel | channel_id, question, created_by, closed_at |
| `poll_options` | Poll choices | poll_id, text, position |
| `poll_votes` | One vote per person and poll | poll_id, user_id, option_id |
| `events` | Community events | server_id, channel_id, title, description, start_at, end_at, created_by |
| `event_rsvps` | Event RSVPs | event_id, user_id, status (going/maybe/not_going) |

### Forum Tables (M22–M23)

| Table | Purpose | Key Fields |
|-------|---------|------------|
| `forum_posts` | Forum posts (meta or page type) | server_id, channel_id, author_id, title, post_type, content (JSONB), vote_score |
| `forum_comments` | Threaded comments on forum posts | post_id, author_id, content, parent_comment_id, vote_score, is_deleted |
| `forum_post_votes` | Up/down votes on posts | post_id, user_id, value (+1/-1) |

### Retention & Notifications (M20–M21)

| Table | Purpose | Key Fields |
|-------|---------|------------|
| `message_attachments` | File attachments metadata | message_id, filename, content_type, storage_path, public_url |
| `dm_notification_preferences` | DM mute settings per user | dm_group_id, user_id, mute_level |
| `notification_preferences` | Per-channel notification level | channel_id, user_id, level |

**Message retention:** `messages.expires_at` defaults to 3 days and `direct_messages.expires_at` to 6 months; `NULL` means the row never expires (messages turned into forum posts). The channel, DM, pin and search queries filter expired rows. The `pg_cron` job `cleanup-expired-messages` (migration 060) deletes them nightly at 02:00 UTC, pinned messages included. It keeps every message that a forum post refers to, because the post displays it. Check its runs with `SELECT start_time, status, return_message FROM cron.job_run_details ORDER BY start_time DESC LIMIT 7;`.

### Auth & Identity (M17–M19 + post-M25)

| Table | Purpose | Key Fields |
|-------|---------|------------|
| `community_invites` | Invite tokens for invite-only mode | token, created_by, used_by, expires_at |
| `direct_message_groups` | DM conversations | id, name, is_group |
| `direct_message_members` | DM group membership | dm_group_id, user_id |

### Integrations Framework (post-M25)

| Table | Purpose | Key Fields |
|-------|---------|------------|
| `integrations` | Registered external apps | name, slug, api_base_url, data_endpoint, auth_mode, ttl_seconds, api_key, app_url, signing_key, enabled |
| `integration_field_schemas` | Fields defined per integration | integration_id, field_key, label, type, visibility_default |
| `user_integrations` | Per-user account connections | integration_id, user_id, synced_data (JSONB), synced_at, external_user_id |
| `user_field_visibility` | Per-user per-field visibility | user_integration_id, field_key, visibility (public/private/hidden) |
| `space_integration_requirements` | Per-space recommended integrations | server_id, integration_id |

### Key Indexes

- `messages(channel_id, created_at DESC)` — primary query pattern
- `audit_log(server_id, created_at DESC)` — moderation queries
- `direct_messages(dm_group_id, created_at DESC)` — DM queries

---

## Permission System (M11)

### Permission Bitfield

Permissions are stored as BIGINT bitfields on `roles.permissions`. User's effective permissions = union of all assigned role permissions, minus per-channel denies, plus per-channel allows.

```
Community:  MANAGE_SPACE, MANAGE_ROLES, MANAGE_INVITES, VIEW_AUDIT_LOG
Channels:   VIEW_CHANNEL, MANAGE_CHANNELS, MANAGE_CATEGORIES
Messaging:  SEND_MESSAGES, ATTACH_FILES, EMBED_LINKS, MENTION_EVERYONE,
            MANAGE_MESSAGES, ADD_REACTIONS
Moderation: KICK_MEMBERS, BAN_MEMBERS, MUTE_MEMBERS, MANAGE_BANS
Members:    CHANGE_NICKNAME, MANAGE_NICKNAMES
Admin:      ADMINISTRATOR (bypasses all checks)
```

### Permission Resolution

```
1. Collect all roles assigned to user for the space
2. Merge role permissions (bitwise OR)
3. If ADMINISTRATOR bit set → grant all permissions
4. Apply channel overrides: (base | allow) & ~deny
5. Final bitfield = effective permissions for user in channel
```

### Default Roles (created per space)

| Role | Preset Permissions |
|------|--------------------|
| Owner | ADMINISTRATOR (system role, cannot be deleted) |
| Admin | All except ADMINISTRATOR |
| Moderator | VIEW_AUDIT_LOG, MANAGE_MESSAGES, KICK_MEMBERS, MUTE_MEMBERS + messaging |
| Member | SEND_MESSAGES, ATTACH_FILES, EMBED_LINKS, ADD_REACTIONS, CHANGE_NICKNAME + VIEW_CHANNEL |

---

## Authentication & Unified Identity

### Auth Flow

1. User signs up via Supabase Auth (email/password or OAuth)
2. Database trigger creates `profiles` row (see "New accounts")
3. JWT issued, stored client-side
4. All API calls include JWT — Supabase RLS validates per-row

### OAuth Providers

- GitHub (primary audience: developers)
- Google (broad accessibility)
- Email/password (fallback)

### Registration Modes (M12)

- **Open**: anyone can register
- **Approval**: registration creates pending request, admin approves
- **Invite-only**: requires invite link to register
- **Closed**: no new registrations

### Unified Identity Across Services

- Single Supabase project = single auth instance
- Each service is a separate frontend SPA on different subdomain
- All services read from the same `profiles` table
- Service-specific data lives in service-specific tables

---

## Real-time Architecture

### Supabase Realtime Channels (M15)

| Purpose | Mechanism | Channel name |
|---------|-----------|-------------|
| Channel messages | Postgres Changes (INSERT/UPDATE/DELETE on `messages`) | `messages:{channelId}` |
| DM messages | Postgres Changes on `direct_messages` | `dm_messages:{groupId}` |
| Global presence | Supabase Presence (started once in AppShell on login) | `presence:community` |
| Typing indicators | Supabase Broadcast (ephemeral, per-channel) | `typing:{channelId}` |

### Connection Strategy

- One WebSocket connection per Supabase client (multiplexed)
- Subscribe to channels on navigation (enter space → subscribe to its channels)
- Unsubscribe on leave
- Reconnect with exponential backoff

---

## Row Level Security (RLS)

### Policy Summary (v1 — existing)

| Table | SELECT | INSERT | UPDATE | DELETE |
|-------|--------|--------|--------|--------|
| `profiles` | Accounts; signed out only id, username, display name and picture | Via auth trigger | Own profile only | — |
| `messages` | Space members | Non-banned members (own author_id) | Text: own; pin: mod+ or Manage Messages (see 073) | Own, mod+ or Manage Messages |
| `members` | Space members | Public spaces directly, others through `join_space(code)` | Role and nickname (admin+, see 070) | Leave, or kick (see 071) |
| `servers` | Public or members | Authenticated | Owner only | Owner only |
| `channels` | Space members | Admin+ or Manage Channels (see 073) | Same | Same |
| `reactions` | Space members | Members (own) | — | Own only |
| `bans` | Space members | Admin+ or Ban Members (see 070) | — | Admin+, Ban Members or Manage Bans |
| `mutes` | Own, and people who may mute | Mod+ or Mute Members (see 074) | Same | Same |
| `channel_categories` | Space members | Admin+, Manage Categories or Manage Space | Same | Same |

### Policy Summary (v2 — M11/M15)

RLS policies use the `private.user_has_permission(server_id, user_id, permission_bit)` function that queries `user_roles` + `roles` + `channel_role_overrides` to evaluate permissions from the bitfield system.

### Policy helper functions (schema `private`, migration 058)

`is_server_member`, `has_role_or_above`, `is_dm_member`, `user_has_permission` and `is_registration_moderator` are building blocks for RLS policies, not part of the app's API. They live in schema `private`, which the Data API does not serve.

- Call them schema-qualified in new policies and functions, e.g. `private.is_server_member(server_id, auth.uid())`. An unqualified call fails when the policy is created.
- Existing policies refer to them by OID, so moving them didn't change any policy.
- EXECUTE stays granted to the roles whose policies call them: Postgres checks it as the querying role when it evaluates a policy.
- `authenticated` and `service_role` have USAGE on `private`, because the `profiles` guard trigger (`guard_profile_update`) resolves `private.is_registration_moderator` by name at run time. `anon` has none.
- Never add `private` to the API's exposed schemas (`[api] schemas` in `supabase/config.toml`, and the dashboard's API settings on hosted projects).

### Function grants (migration 061)

A new function is closed until its migration opens it. In `public` only `service_role` may execute it; in `private` no API role may.

- **RPCs:** grant the roles that call them, e.g. `GRANT EXECUTE ON FUNCTION public.my_rpc(UUID) TO authenticated;`.
- **Helpers used by policies, CHECK constraints or column defaults** (also in `private`): grant the roles that run the query. Without it the query fails with 42501.
- **Trigger functions:** no grant needed.
- **`CREATE OR REPLACE`** keeps a function's grants. After `DROP` + `CREATE`, grant them again.
- **SQL suites:** `pg_temp` helper functions called after `SET ROLE` need a grant too.
- **Schema `extensions`** keeps the Postgres default (everyone).

### Spaces, roles and invite codes (migration 068)

- **Roles count for members only** and end with the membership: a trigger on `members` removes them. Somebody who comes back starts without roles.
- **Invite codes** are created by the database (`space_invite_codes`) and readable by the members of the space. `get_space_by_invite(code)` shows the space before joining, `join_space(code)` adds the signed-in user, `regenerate_space_invite(space)` needs ownership or Manage Space. Without a code, people join public spaces only.
- **The community's owner:** the first account becomes owner while `setup_complete` is false. After that a missing owner is set by hand as `postgres`: `UPDATE community_settings SET owner_id = '<id>';`.

### Banning, removing and changing members (migration 070)

- **Who may ban:** the space's owner, admins, and roles with Ban Members (`private.can_ban`).
- **Whom:** nobody can act on themselves or on the space's owner, and people who may ban are for the owner only (`private.can_act_on_member`). The same holds for removing a member (071) and for changing a member's role, which needs an admin. The app hides the buttons with `canActOnMember` (`src/lib/permissions.ts`).
- **A ban ends the membership**, and with it the roles: a trigger on `bans`. The app only adds the ban.

### Roles and kicking (migration 071)

- **Handing out:** with Manage Roles, people create, change and give roles whose permissions they hold themselves through their roles (`private.can_grant`). What every member has always counts; the base role doesn't. The space's owner and administrators hold everything. Only the owner makes system roles.
- **Taking away:** the same. System roles, roles that allow banning, and the roles of people who may ban are for the owner only (`private.can_change_role`, `can_act_on_member`).
- **Kicking** (`private.can_kick`): admins as described for 070. Moderators and roles with Kick Members remove plain members: base role member, and no role that gives them more than every member has.
- **Memberships:** `authenticated` may update only `role` and `nickname`. Only the owner gives the base role `owner`. **A new column of `members` that the app changes needs its own `GRANT`.**
- **In the app:** `canSanctionMember`, `grantablePermissions` and `canChangeRole` in `src/lib/permissions.ts` follow these rules. Moderators and above keep the buttons of their base role next to custom roles.
- **A refused delete is no error for the API**, it just finds no row. `members.kick`, `bans.remove`, `mutes.remove`, `roles.delete`, `roles.removeRole`, `messages.delete`, `channels.delete`, `categories.delete`, `polls.delete` and `events.delete` therefore count the rows and fail if there are none.

### Giving roles, polls and events (migration 072)

- **Giving roles:** `MemberRoles` in the member window (`MemberProfilePanel`) shows the extra roles of a person and lets people who may hand them out change them (`canGiveRole`, `canActOnMember` with the roles of the person). It asks before a role that allows banning, because only the owner takes that one away. The database gives roles to members of the role's space only.
- **Base role:** changing it needs the base role admin or above; Manage Roles isn't enough. The app offers it accordingly.
- **Polls:** members make them, the author adds the answers. The author, moderators and roles with Manage Messages close them, for good. Votes need an open poll and an answer of that poll.
- **Events:** made by moderators and roles with Manage Messages; a channel has to belong to the same space. Members reply for themselves.
- **Deleting** (073): the author, while a member of the space, and those who moderate. Answers, votes and replies go too.
- **Columns:** `authenticated` may insert only what the app sends and update only `polls.closed_at`; votes and replies are upserts and keep table-wide `UPDATE`. **A new column of `polls`, `poll_options` or `events` that the app writes needs its own `GRANT`.**

### Messages and channels (migration 073)

- **Either is enough:** the base role or a role of the space. `private.can_moderate` is the base role moderator or Manage Messages, `private.can_manage_channels` the base role admin or Manage Channels. **Use these two in new rules** instead of asking for only one of them.
- **Messages:** only the author changes the text (trigger `guard_message_text`); those who moderate pin, delete and make forum posts of messages. `authenticated` updates only `content`, `edited_at`, `is_pinned`, `expires_at` and `forum_post_id`, so a message stays in its channel, with its author and date.
- **Channels:** `authenticated` updates only `name`, `description`, `slowmode_seconds`, `position` and `category_id`, so a channel stays in its space.
- **A new column of `messages` or `channels` that the app changes needs its own `GRANT`.**
- Automod rules, reports, the audit log and handing out roles still need a role of the space, whatever the base role.

### Muting, categories and roles for new members (migration 074)

- **Who mutes whom** (`private.can_mute`): the same people as for kicking, with Mute Members in place of Kick Members; both use `private.can_sanction`. Whoever may mute somebody may also unmute them. Leaving and coming back doesn't lift a mute.
- **What it does:** a muted person writes no messages, forum posts, comments or polls in that space and changes no text there, until the mute is lifted or `expires_at` has passed. Reading, voting, reacting and deleting their own things stays possible, and so does everything in other spaces and in direct messages. The rules are the restrictive policies `…_not_muted`, on top of those for writing. **A new table people write in needs one too** (`private.is_muted`), and a `SECURITY DEFINER` function that writes for somebody asks itself, like `discuss_board`.
- **In the app:** the page asks for the mutes again when something can't be sent, says so, and keeps the text.
- **Categories** (`private.can_manage_categories`): `authenticated` updates only `name` and `position`, so a category stays in its space. Deleting one leaves its channels without a category.
- **New members** get every role with `is_default` from the trigger `members_give_default_roles`, however they joined. People who are already members get nothing.

### New accounts (migration 074)

- `handle_new_user` makes the profile. The username is the one from the sign-up form; otherwise it is made from the login name at the provider, the full name, or the first part of the email address, in this order. A name that is taken gets `_` and eight characters of the account's id.
- **The home space** (migration 075): the trigger `profiles_join_home_space` makes a new account a member of `community_settings.home_space_id`, if that space is public and `registration_mode` is `open`. Existing accounts are left alone, and whoever leaves stays out. After the welcome tour the app opens it.
- **What the sign-up page offers** comes from the Auth settings of the instance (`auth.signInMethods`, `src/lib/signInMethods.ts`): GitHub and Google when they are switched on in Supabase, email and password only if no confirmation mail is needed or `VITE_EMAIL_SIGN_UP=true` says that the instance's own SMTP server works. Signing in with a password is always offered.
- `/register` keeps `?redirect=` like `/login`, so an invite link leads back to the invite.

### Profiles without an account (migration 069)

`anon` reads `id`, `username`, `display_name` and `avatar_url`; `select('*')` on `profiles` fails signed out. A new column stays closed to `anon` unless its migration grants it. The public site needs `username` and `display_name`.

### Sign-in and email links

The session arrives in the part of the address after `#`. The route guard waits until auth-js has read it and then drops it. `/reset-password` and `/confirm-email` get the kind of the link as `?type=`.

### Forum write rules (migration 066)

Writing in the forum needs membership in the post's space: posts, comments, votes and reactions, also after an update. Users write only these columns; author, place and score stay as they are:

- `forum_posts`: `title`, `body`, `content`, `updated_by`, `is_deleted` (on insert also `space_id`, `type`, `created_by`, `source_message_id`)
- `forum_comments`: `content`, `edited_at`, `is_deleted` (on insert `post_id`, `parent_comment_id`, `author_id`, `content`)

**A new column that the app writes needs its own `GRANT`** in the migration that adds it.

### Boards (migrations 065 and 067)

A board is a hand-picked collection of sources with a note on each. `boards.status` is `private`, `published` (readable signed out) or `hidden` (by a moderator).

- **Home space:** `community_settings.home_space_id` names the space whose roles decide who may publish. Only the community owner changes it; while it is empty, nobody can publish.
- **Writing:** the API writes a board's `title` and `intro` and the items. `status`, `slug`, `owner_id` and the origin change only through `publish_board`, `unpublish_board`, `hide_board`, `restore_board`, `copy_board` and `discuss_board`.
- **A published board** has an introduction and at least two items, each with a note. A constraint trigger checks this at the end of every transaction, so replace items in one request, or add before you delete.
- **`slug`** is given at the first publication and then kept. `new` is reserved for the page `/boards/new`.
- **Sections** are a text on each item; they appear in the order of their first item.
- Titles, introductions and notes are plain text: never render them as HTML. Links are `https` only.
- **Discussion:** `discuss_board` returns the board's forum thread in its space and starts it if there is none. Members of the space only.
- **App:** rules and texts in `src/lib/boards.ts`, permissions in `useBoardAccess`, pages `BoardsPage`, `BoardPage` and `BoardEditorPage` in `PageShell` (top navigation and one column; `AppShell` stays for conversations). New boards are created in the home space, so that they can be published later.

---

## UI Architecture

### Layout Structure (current)

```
┌──────────────────────────────────────────────────────────┐
│  Top Bar (user avatar, search, settings, notifications)  │
├─────┬────────────┬───────────────────────────┬───────────┤
│  S  │  Channel   │     Message Area          │  Member   │
│  p  │  List      │                           │  List     │
│  a  │            │                           │           │
│  c  │  #general  │  Messages...              │  @user1   │
│  e  │  #help     │                           │  @user2   │
│     │  #random   │                           │  @user3   │
│  S  │            │                           │           │
│  i  │  ────────  │  ┌─────────────────────┐  │           │
│  d  │  DMs       │  │ Message Input       │  │           │
│  e  │            │  └─────────────────────┘  │           │
│  b  │            │                           │           │
│  a  │            │                           │           │
│  r  │            │                           │           │
├─────┴────────────┴───────────────────────────┴───────────┤
│  Status Bar (typing indicators)                          │
└──────────────────────────────────────────────────────────┘
```

### Layout Structure (M12 — community sidebar)

```
┌──────────────────────────────────────────────────────────┐
│  Community Header (logo + name)                          │
├──────────────┬────────────┬──────────────────┬───────────┤
│  Space       │  Channel   │  Message Area    │  Member   │
│  List        │  List      │                  │  List     │
│              │            │                  │           │
│  Public      │  #general  │  Messages...     │  @user1   │
│  ─ general   │  #help     │                  │  @user2   │
│  ─ help      │            │                  │           │
│  ─ showcase  │            │                  │           │
│              │            │                  │           │
│  Private     │  ───────── │  ┌────────────┐  │           │
│  ─ staff     │            │  │ Input      │  │           │
│  ─ vip       │            │  └────────────┘  │           │
│              │            │                  │           │
│  [Browse]    │            │                  │           │
│  [Create]    │            │                  │           │
├──────────────┴────────────┴──────────────────┴───────────┤
│  User bar (avatar, status, settings)                     │
└──────────────────────────────────────────────────────────┘
```

### Design System

- Dark theme (slate-950 bg, slate-50 text)
- Shared Tailwind `@theme` tokens with TypeScript course
- Same font stack (Inter/system)
- Presence colors: green=online, yellow=idle, red=DND, gray=offline
- Role colors: custom hex per role, displayed on names

---

## Directory Structure

```
src/
├── components/
│   ├── layout/          -- AppShell, CommunitySidebar, ChannelSidebar, MemberSidebar
│   ├── chat/            -- EmojiPicker, MessageSearch, MessageAttachments
│   ├── dm/              -- DmConversationPane
│   ├── forum/           -- ForumPostCard, ForumCommentsPanel, ForumCommentTree, BlockEditor, BlockRenderer
│   ├── server/          -- CreateServerDialog, JoinServerDialog, ChannelPermissionsPanel
│   ├── user/            -- UserAvatar, PresenceIndicator, UserProfileModal, SetupWizard, OnboardingTour
│   ├── moderation/      -- AuditLogViewer, ReportDialog
│   ├── integrations/    -- AdminIntegrationsPage sub-components
│   └── ui/              -- ContextMenu, ToastContainer, ConfirmDialog, SkeletonLoader, EmptyState
├── composables/
│   ├── useAuth.ts, useProfile.ts, useServers.ts, useChannels.ts, useMessages.ts
│   ├── usePresence.ts, useTyping.ts, useReactions.ts, useUnread.ts, useDMs.ts
│   ├── useMembers.ts, useCategories.ts, useMentions.ts, useMessageSearch.ts, useDmUnread.ts
│   ├── useRoles.ts, usePermissions.ts
│   ├── useCommunity.ts
│   ├── useAuditLog.ts, useReports.ts, useMutes.ts
│   ├── usePolls.ts, useEvents.ts
│   ├── useRealtime.ts, useSidebarPanel.ts, useSessionSync.ts
│   ├── useForumPosts.ts, useForumComments.ts
│   ├── useIntegrations.ts, useUserIntegrations.ts, useSpaceRequirements.ts
│   ├── useNotificationPreferences.ts, useDmNotificationPreferences.ts
│   └── useAdminStats.ts
├── stores/
│   ├── auth.ts, servers.ts, channels.ts, messages.ts, dms.ts, ui.ts
│   ├── reactions.ts, mentions.ts, categories.ts, toast.ts, contextMenu.ts
│   ├── roles.ts, community.ts, reports.ts, presence.ts, dmTabs.ts
│   └── polls.ts, events.ts
├── lib/
│   ├── supabase.ts, types.ts, markdown.ts, mentions.ts, contextMenuItems.ts
│   ├── permissions.ts, auditLog.ts, automod.ts
│   └── backend/ -- types.ts, index.ts, local.ts, supabase-backend.ts
├── pages/
│   ├── LoginPage.vue, RegisterPage.vue, DMPage.vue, SettingsPage.vue
│   ├── ServerPage.vue, ServerSettingsPage.vue, InvitePage.vue
│   ├── LandingPage.vue, CommunitySettingsPage.vue
│   ├── ModQueuePage.vue, AdminApprovalsPage.vue, AdminDashboardPage.vue
│   ├── AdminIntegrationsPage.vue
│   ├── ResetPasswordPage.vue, ConfirmEmailPage.vue, AuthBridgePage.vue
│   ├── JoinCommunityPage.vue, MemberDirectoryPage.vue
│   ├── UserProfilePage.vue
│   └── NotFoundPage.vue, ErrorPage.vue
└── router.ts
```

---

## Routing

### Current Routes

```
/                                   -- landing page (public)
/login                              -- login page
/register                           -- registration page
/reset-password                     -- password reset completion
/confirm-email                      -- email verification handler
/auth/bridge                        -- auth bridge federated login
/channels/@me                       -- DM list (home)
/channels/@me/:dmGroupId            -- DM conversation
/spaces/:spaceId/:channelId         -- space channel view
/settings                           -- user settings
/spaces/:spaceId/settings           -- space settings
/invite/:code                       -- join via invite
/join/:token                        -- join via community invite token
/community/members                  -- member directory
/u/:username                        -- user profile page
/admin                              -- admin dashboard
/admin/community                    -- community settings
/admin/modqueue                     -- mod queue
/admin/approvals                    -- registration approvals
/admin/integrations                 -- integrations management
/404                                -- not found page
* → /404                            -- catch-all
```

---

## Milestone Dependencies

```
M11 (Roles & Permissions) ──┐
                             ├─→ M13 (Moderation) ──┐
M12 (Spaces & Community) ───┤                       ├─→ M15 (Real-time) ──→ M16–M19 ──→ M20 ──→ M21 ──→ M22 ──→ M23 ──→ M24 ──→ M25 ──→ Integrations
                             └─→ M14 (Engagement) ──┘
```

---

## Scaling Strategy

| Stage | Users | Backend | Cost |
|-------|-------|---------|------|
| Launch | <50 concurrent | Supabase Free | $0/mo |
| Growth | 50-500 concurrent | Supabase Pro | $25/mo |
| Scale | 500+ concurrent | Self-hosted Supabase on netcup VPS | ~€10-20/mo |

### Performance Patterns

- **Message pagination**: 50 messages at a time, infinite scroll up
- **Virtual scrolling**: Only render visible messages in DOM
- **Message cache**: Pinia store holds last N messages per channel, evicts old channels
- **Presence batching**: Supabase Presence handles diffing — only changes broadcast
- **Image optimization**: Client-side thumbnails before upload, lazy loading
- **Connection pooling**: Single Supabase client, multiplexed channels
- **Permission caching**: Computed permissions cached per space, invalidated on role change

---

## Cross-Service Integration (Post-M15)

- TypeScript course frontend swaps localStorage auth for Supabase Auth
- Same JWT / user ID across all services
- Auto-create `#typescript-course` channel in a public learning space
- Course progress achievements post to chat (opt-in)
- Each new service gets: own static frontend on subdomain, own tables in shared Supabase project, access to same `profiles` + `auth.users`

---

*Extracted from PROJECT_SPECIFICATIONS.md — Protosphere Architecture Document*
