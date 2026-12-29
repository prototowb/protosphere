import { createRouter, createWebHistory, type RouteLocationNormalized, type RouteLocationRaw } from 'vue-router'
import { useAuthStore } from '@/stores/auth'
import { resolveLoginRedirect } from '@/lib/loginRedirect'

const publicRoutes = ['login', 'register', 'landing', 'reset-password', 'confirm-email', 'not-found', 'error', 'join-community', 'auth-bridge']

const router = createRouter({
  history: createWebHistory(),
  routes: [
    {
      path: '/',
      name: 'landing',
      component: () => import('@/pages/LandingPage.vue'),
    },
    {
      path: '/login',
      name: 'login',
      component: () => import('@/pages/LoginPage.vue'),
    },
    {
      path: '/register',
      name: 'register',
      component: () => import('@/pages/RegisterPage.vue'),
    },
    {
      path: '/channels/@me',
      name: 'dms',
      component: () => import('@/pages/DMPage.vue'),
    },
    {
      path: '/channels/@me/:dmGroupId',
      name: 'dm-conversation',
      component: () => import('@/pages/DMPage.vue'),
    },
    {
      path: '/channels/:serverId/:channelId',
      name: 'server-channel',
      component: () => import('@/pages/ServerPage.vue'),
      alias: '/spaces/:serverId/:channelId',
    },
    {
      path: '/spaces/:serverId/forum/:postId',
      name: 'forum-post',
      component: () => import('@/pages/ServerPage.vue'),
    },
    {
      path: '/settings',
      name: 'settings',
      component: () => import('@/pages/SettingsPage.vue'),
    },
    {
      path: '/settings/profile',
      name: 'settings-profile',
      component: () => import('@/pages/SettingsPage.vue'),
    },
    {
      path: '/servers/:serverId/settings',
      name: 'server-settings',
      component: () => import('@/pages/ServerSettingsPage.vue'),
    },
    {
      path: '/admin',
      name: 'admin-dashboard',
      component: () => import('@/pages/AdminDashboardPage.vue'),
    },
    {
      path: '/admin/community',
      name: 'community-settings',
      component: () => import('@/pages/CommunitySettingsPage.vue'),
    },
    {
      path: '/admin/modqueue',
      name: 'mod-queue',
      component: () => import('@/pages/ModQueuePage.vue'),
    },
    {
      path: '/admin/integrations',
      name: 'admin-integrations',
      component: () => import('@/pages/AdminIntegrationsPage.vue'),
    },
    {
      path: '/invite/:code',
      name: 'invite',
      component: () => import('@/pages/InvitePage.vue'),
    },
    {
      path: '/reset-password',
      name: 'reset-password',
      component: () => import('@/pages/ResetPasswordPage.vue'),
    },
    {
      path: '/confirm-email',
      name: 'confirm-email',
      component: () => import('@/pages/ConfirmEmailPage.vue'),
    },
    {
      path: '/admin/approvals',
      name: 'admin-approvals',
      component: () => import('@/pages/AdminApprovalsPage.vue'),
    },
    {
      path: '/join/:token',
      name: 'join-community',
      component: () => import('@/pages/JoinCommunityPage.vue'),
    },
    {
      path: '/auth/bridge',
      name: 'auth-bridge',
      component: () => import('@/pages/AuthBridgePage.vue'),
    },
    {
      // Sign in to apps with Protosphere: Supabase Auth OAuth server consent
      // page ([auth.oauth_server]). Not public: signed-out visitors go to
      // /login?redirect= and come back here (PTSPH-213).
      path: '/oauth/consent',
      name: 'oauth-consent',
      component: () => import('@/pages/OAuthConsentPage.vue'),
    },
    {
      path: '/community/members',
      name: 'community-members',
      component: () => import('@/pages/MemberDirectoryPage.vue'),
    },
    {
      path: '/boards',
      name: 'boards',
      component: () => import('@/pages/BoardsPage.vue'),
    },
    {
      path: '/boards/new',
      name: 'board-new',
      component: () => import('@/pages/BoardEditorPage.vue'),
    },
    {
      // :board is the address (slug) of a published board, or any board's id
      path: '/boards/:board',
      name: 'board',
      component: () => import('@/pages/BoardPage.vue'),
    },
    {
      path: '/boards/:board/edit',
      name: 'board-edit',
      component: () => import('@/pages/BoardEditorPage.vue'),
    },
    {
      path: '/u/:username',
      name: 'user-profile',
      component: () => import('@/pages/UserProfilePage.vue'),
    },
    {
      path: '/404',
      name: 'not-found',
      component: () => import('@/pages/NotFoundPage.vue'),
    },
    {
      path: '/error',
      name: 'error',
      component: () => import('@/pages/ErrorPage.vue'),
      props: (route) => ({ error: route.query.error as string | undefined }),
    },
    {
      path: '/:pathMatch(.*)*',
      name: 'catch-all',
      component: () => import('@/pages/NotFoundPage.vue'),
    },
  ],
})

/**
 * The way back from a sign-in or an email link carries the new session in the
 * part of the address after `#`. auth-js has read it by the time the auth state
 * is known; after that it must not stay in the address bar, the tab's history
 * or a `?redirect=`.
 */
const SESSION_IN_HASH = /(?:^#|&)(?:access_token|refresh_token|provider_token|provider_refresh_token)=/
/** Pages behind an email link: they open with the session the link has set up. */
const emailLinkRoutes = ['reset-password', 'confirm-email']

export async function authGuard(to: RouteLocationNormalized): Promise<boolean | RouteLocationRaw> {
  const authStore = useAuthStore()
  if (SESSION_IN_HASH.test(to.hash)) {
    await authStore.whenLoaded()
    const type = new URLSearchParams(to.hash.slice(1)).get('type')
    const query = type && emailLinkRoutes.includes(to.name as string) ? { ...to.query, type } : to.query
    return { path: to.path, query, hash: '', replace: true }
  }

  const isPublic = publicRoutes.includes(to.name as string)

  // On a direct load or reload the session is still being restored.
  if (authStore.loading) {
    // Public pages open straight away, as before: some of them (password
    // reset, invite and bridge links) arrive with a session that is set up
    // during this load, and must not be sent elsewhere while it is.
    if (isPublic) return true
    // Other pages wait for the initial auth state, so they never mount
    // signed out, and a signed-in visitor never sees the login page.
    await authStore.whenLoaded()
  }

  // Redirect unauthenticated users to login
  if (!authStore.isAuthenticated && !isPublic) {
    return { name: 'login', query: { redirect: to.fullPath } }
  }

  // Redirect authenticated users away from public pages. On /login, honour
  // `?redirect=` (lib/loginRedirect.ts), which may point at a sibling app.
  if (authStore.isAuthenticated && isPublic) {
    if (emailLinkRoutes.includes(to.name as string) && to.query.type) return true
    if (to.name !== 'login') return { name: 'dms' }
    const target = resolveLoginRedirect(to.query.redirect)
    if (target.external) {
      window.location.assign(target.href)
      return false
    }
    return target.href
  }

  return true
}

router.beforeEach(authGuard)

export default router
