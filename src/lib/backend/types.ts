import type { Profile, Server, SpaceInvitation, Channel, ChannelCategory, Member, Message, Attachment, Reaction, Ban, DirectMessageGroup, DirectMessage, Role, UserRole, ChannelRoleOverride, CommunitySettings, SpaceVisibility, SpaceType, AuditLog, AuditLogAction, Report, ReportCategory, ReportStatus, Mute, AutomodRule, Poll, PollOption, PollVote, PollWithResults, AppEvent, EventRsvp, RsvpStatus, CommunityInvite, CommunityInviteUsage, NotificationPreference, NotificationLevel, DmNotificationPreference, ForumPost, ForumPostType, ForumCollaborator, ForumComment, ForumCommentVote, ForumCommentReaction, ForumVote, PageContent, Integration, IntegrationFieldSchema, UserIntegration, UserFieldVisibility, FieldVisibility, SpaceIntegrationRequirement, AuthBridgeResult, Board, BoardItem, BoardSummary, BoardWithItems } from '@/lib/types'

export interface AuthUser {
  id: string
  email: string
}

export interface AuthSession {
  user: AuthUser
  access_token: string
}

export type DmGroupWithMeta = DirectMessageGroup & {
  otherUser: Profile
  lastMessage: DirectMessage | null
}

/** Which ways of creating an account or signing in work on this instance. */
export interface SignInMethods {
  github: boolean
  google: boolean
  /** New accounts with an email address and a password. Signing in with one always works. */
  emailSignUp: boolean
}

export interface Backend {
  auth: {
    /** Never rejects: if it can't be found out, GitHub only. */
    signInMethods(): Promise<SignInMethods>
    login(email: string, password: string): Promise<void>
    register(email: string, password: string, username: string): Promise<{ needsConfirmation: boolean }>
    loginWithOAuth(provider: string): Promise<void>
    logout(): Promise<void>
    logoutGlobal(): Promise<void>
    /**
     * Whether the stored session was ended in this browser by another
     * protocode.xyz app (single sign-out, see lib/singleSignOut.ts).
     * Synchronous and never throws; false when it can't tell.
     */
    isSignedOutElsewhere(): boolean
    resetPassword(email: string): Promise<void>
    updatePassword(newPassword: string): Promise<void>
    init(onSession: (session: AuthSession | null) => void): void
  }
  profiles: {
    get(id: string): Promise<Profile>
    update(id: string, updates: Partial<Profile>): Promise<Profile>
    uploadAvatar(userId: string, file: File): Promise<string>
    search(query: string, excludeUserId: string): Promise<Profile[]>
    getByUsername(username: string): Promise<Profile>
    updatePage(userId: string, page: PageContent | null): Promise<Profile>
    completeOnboarding(userId: string): Promise<void>
    listPending(): Promise<Profile[]>
    approve(userId: string): Promise<void>
    reject(userId: string): Promise<void>
  }
  servers: {
    list(userId: string): Promise<Server[]>
    get(id: string): Promise<Server>
    create(data: { name: string; description?: string; icon_url?: string | null; visibility?: SpaceVisibility; space_type?: SpaceType; sort_order?: number }, ownerId: string): Promise<Server>
    update(id: string, updates: Partial<Pick<Server, 'name' | 'description' | 'icon_url' | 'is_public'>>): Promise<Server>
    delete(id: string): Promise<void>
    /** The space a code belongs to; rejects if the code is unknown. */
    getByInviteCode(code: string): Promise<SpaceInvitation>
    /** For members of the space. */
    getInviteCode(id: string): Promise<string>
    /** Joins the space of the code as the signed-in user. Returns its id. */
    joinWithCode(code: string): Promise<string>
    regenerateInviteCode(id: string): Promise<string>
  }
  channels: {
    list(serverId: string): Promise<Channel[]>
    get(id: string): Promise<Channel>
    create(data: { server_id: string; name: string; description?: string; is_default?: boolean; category_id?: string | null }): Promise<Channel>
    update(id: string, updates: Partial<Pick<Channel, 'name' | 'description' | 'slowmode_seconds' | 'position' | 'category_id'>>): Promise<Channel>
    delete(id: string): Promise<void>
  }
  categories: {
    list(serverId: string): Promise<ChannelCategory[]>
    create(data: { server_id: string; name: string }): Promise<ChannelCategory>
    update(id: string, updates: Partial<Pick<ChannelCategory, 'name' | 'position'>>): Promise<ChannelCategory>
    delete(id: string): Promise<void>
  }
  members: {
    list(serverId: string): Promise<(Member & { profile: Profile })[]>
    getMyRoles(userId: string): Promise<{ server_id: string; role: string }[]>
    join(serverId: string, userId: string): Promise<Member>
    leave(serverId: string, userId: string): Promise<void>
    /** Removes somebody else; rejects if the signed-in user may not. */
    kick(serverId: string, userId: string): Promise<void>
    updateRole(serverId: string, userId: string, role: Member['role']): Promise<Member>
  }
  messages: {
    list(channelId: string, before?: string, limit?: number): Promise<{ messages: (Message & { profile: Profile })[]; hasMore: boolean }>
    send(channelId: string, authorId: string, content: string, replyToId?: string | null, attachments?: Attachment[]): Promise<Message & { profile: Profile }>
    edit(id: string, content: string): Promise<Message>
    delete(id: string): Promise<void>
    pin(id: string): Promise<Message>
    unpin(id: string): Promise<Message>
    listPinned(channelId: string): Promise<(Message & { profile: Profile })[]>
    upload(file: File, userId: string): Promise<{ path: string; publicUrl: string }>
    search(channelId: string, query: string, limit?: number): Promise<(Message & { profile: Profile })[]>
  }
  reactions: {
    listByChannel(channelId: string): Promise<Reaction[]>
    add(messageId: string, userId: string, emoji: string): Promise<Reaction>
    remove(messageId: string, userId: string, emoji: string): Promise<void>
  }
  bans: {
    list(serverId: string): Promise<(Ban & { profile: Profile })[]>
    add(serverId: string, userId: string, bannedBy: string, reason?: string): Promise<Ban>
    remove(serverId: string, userId: string): Promise<void>
    check(serverId: string, userId: string): Promise<boolean>
  }
  dm: {
    listGroups(userId: string): Promise<DmGroupWithMeta[]>
    getOrCreate(userId: string, otherUserId: string): Promise<DirectMessageGroup>
    listMessages(dmGroupId: string): Promise<(DirectMessage & { profile: Profile })[]>
    sendMessage(dmGroupId: string, authorId: string, content: string, replyToId?: string | null): Promise<DirectMessage & { profile: Profile }>
    editMessage(id: string, content: string): Promise<DirectMessage>
    deleteMessage(id: string): Promise<void>
  }
  community: {
    get(): Promise<CommunitySettings>
    update(updates: Partial<Pick<CommunitySettings, 'name' | 'description' | 'logo_url' | 'banner_url' | 'registration_mode' | 'rules' | 'welcome_message' | 'setup_complete' | 'owner_id' | 'home_space_id'>>): Promise<CommunitySettings>
  }
  roles: {
    list(serverId: string): Promise<Role[]>
    create(data: { server_id: string; name: string; color?: string | null; icon?: string | null; permissions?: string; position?: number; is_default?: boolean }): Promise<Role>
    update(id: string, updates: Partial<Pick<Role, 'name' | 'color' | 'icon' | 'position' | 'permissions' | 'is_default'>>): Promise<Role>
    delete(id: string): Promise<void>
    listUserRoles(serverId: string, userId: string): Promise<Role[]>
    assignRole(userId: string, roleId: string): Promise<UserRole>
    removeRole(userId: string, roleId: string): Promise<void>
    listChannelOverrides(channelId: string): Promise<ChannelRoleOverride[]>
    setChannelOverride(channelId: string, roleId: string, allow: string, deny: string): Promise<ChannelRoleOverride>
    deleteChannelOverride(channelId: string, roleId: string): Promise<void>
  }
  audit_log: {
    log(serverId: string | null, actorId: string, action: AuditLogAction, targetType: AuditLog['target_type'], targetId: string, details?: Record<string, unknown>): Promise<void>
    list(serverId?: string | null, offset?: number, limit?: number): Promise<AuditLog[]>
  }
  reports: {
    // reporter_profile = the user who filed the report; reviewer_profile = the mod who reviewed it
    list(serverId?: string | null, status?: ReportStatus, offset?: number, limit?: number): Promise<Array<Report & { reporter_profile: Profile; reviewer_profile: Profile | null }>>
    create(data: { reporter_id: string; reported_type: Report['reported_type']; reported_id: string; server_id?: string | null; category: ReportCategory; description: string }): Promise<Report>
    update(id: string, updates: { status?: ReportStatus; reviewed_by?: string | null; resolution?: string }): Promise<Report>
  }
  mutes: {
    // user_profile = the muted user; muted_by_profile = the mod who muted them
    list(serverId: string): Promise<Array<Mute & { user_profile: Profile; muted_by_profile: Profile }>>
    add(serverId: string, userId: string, mutedBy: string, reason?: string, expiresAt?: string | null): Promise<Mute>
    remove(serverId: string, userId: string): Promise<void>
    check(serverId: string, userId: string): Promise<Mute | null>
  }
  automod_rules: {
    list(serverId: string): Promise<AutomodRule[]>
    create(data: Omit<AutomodRule, 'id' | 'created_at' | 'enabled'> & { enabled?: boolean }): Promise<AutomodRule>
    update(id: string, updates: Partial<Pick<AutomodRule, 'name' | 'rule_type' | 'config' | 'action' | 'enabled'>>): Promise<AutomodRule>
    delete(id: string): Promise<void>
  }
  forum: {
    createPost(spaceId: string, type: ForumPostType, title: string, createdBy: string, sourceMessageId?: string | null, body?: string | null): Promise<ForumPost>
    getPost(postId: string): Promise<ForumPost & { created_by_profile: Profile; source_message: (Message & { profile: Profile }) | null; collaborators: (ForumCollaborator & { user: Profile })[] }>
    listBySpace(spaceId: string): Promise<(ForumPost & { created_by_profile: Profile })[]>
    deletePost(postId: string): Promise<void>
    updatePageContent(postId: string, content: PageContent, updatedBy: string, title?: string): Promise<ForumPost>
    addCollaborator(postId: string, userId: string, invitedBy: string): Promise<ForumCollaborator & { user: Profile }>
    listCollaborators(postId: string): Promise<(ForumCollaborator & { user: Profile })[]>
    removeCollaborator(postId: string, userId: string): Promise<void>
    addComment(postId: string, authorId: string, content: string, parentCommentId?: string | null): Promise<ForumComment & { profile: Profile }>
    editComment(commentId: string, authorId: string, content: string): Promise<ForumComment & { profile: Profile }>
    deleteComment(commentId: string, authorId: string): Promise<void>
    listComments(postId: string): Promise<(ForumComment & { profile: Profile })[]>
    vote(postId: string, userId: string, value: 1 | -1): Promise<ForumVote>
    removeVote(postId: string, userId: string): Promise<void>
    getUserVote(postId: string, userId: string): Promise<ForumVote | null>
    voteComment(commentId: string, userId: string, value: 1 | -1): Promise<ForumCommentVote>
    removeCommentVote(commentId: string, userId: string): Promise<void>
    getUserCommentVotes(postId: string, userId: string): Promise<ForumCommentVote[]>
    reactToComment(commentId: string, userId: string, emoji: string): Promise<ForumCommentReaction>
    removeCommentReaction(commentId: string, userId: string, emoji: string): Promise<void>
    listCommentReactions(postId: string): Promise<ForumCommentReaction[]>
  }
  boards: {
    /** Published boards, newest first. */
    listPublished(): Promise<BoardSummary[]>
    /** The user's own boards, last changed first. */
    listOwn(userId: string): Promise<BoardSummary[]>
    /** Boards a moderator has hidden: the user's own, or those they moderate. */
    listHidden(): Promise<BoardSummary[]>
    /** By id or by address (slug). Null if there is none or it isn't visible to the user. */
    get(idOrSlug: string): Promise<BoardWithItems | null>
    create(data: { space_id: string; title: string }): Promise<Board>
    update(id: string, updates: Partial<Pick<Board, 'title' | 'intro'>>): Promise<Board>
    /** Replaces the board's items with these. */
    saveItems(id: string, items: Omit<BoardItem, 'board_id' | 'created_at'>[]): Promise<void>
    delete(id: string): Promise<void>
    /** The address is needed the first time only. Returns the board's address. */
    publish(id: string, slug?: string): Promise<string>
    unpublish(id: string): Promise<void>
    hide(id: string): Promise<void>
    restore(id: string): Promise<void>
    /** Returns the id of the new private board. */
    copy(id: string): Promise<string>
    /** The board's forum thread; starts it with `body` if there is none yet. Returns the post's id. */
    discuss(id: string, body: string): Promise<string>
  }
  polls: {
    create(channelId: string, question: string, options: string[], createdBy: string): Promise<Poll & { options: PollOption[] }>
    vote(pollId: string, optionId: string, userId: string): Promise<PollVote>
    getResults(pollId: string, userId: string): Promise<PollWithResults>
    close(pollId: string): Promise<Poll>
    delete(pollId: string): Promise<void>
    listByChannel(channelId: string, userId: string): Promise<PollWithResults[]>
  }
  events: {
    list(serverId: string): Promise<AppEvent[]>
    create(data: { server_id: string; channel_id?: string | null; title: string; description?: string; start_at: string; end_at?: string | null; created_by: string }): Promise<AppEvent>
    rsvp(eventId: string, userId: string, status: RsvpStatus): Promise<EventRsvp>
    getRsvps(eventIds: string[]): Promise<EventRsvp[]>
    delete(eventId: string): Promise<void>
  }
  community_invites: {
    create(data: { created_by: string; usage: CommunityInviteUsage; max_uses?: number | null; expires_at?: string | null }): Promise<CommunityInvite>
    validate(token: string): Promise<CommunityInvite | null>
    use(token: string, userId: string): Promise<void>
    list(createdBy: string): Promise<CommunityInvite[]>
    revoke(id: string): Promise<void>
  }
  notification_preferences: {
    get(userId: string, channelId: string): Promise<NotificationPreference | null>
    set(userId: string, channelId: string, level: NotificationLevel): Promise<NotificationPreference>
    listForUser(userId: string): Promise<NotificationPreference[]>
  }
  dm_notification_preferences: {
    get(userId: string, groupId: string): Promise<DmNotificationPreference | null>
    set(userId: string, groupId: string, muted: boolean): Promise<void>
  }
  integrations: {
    // Admin: manage integration registrations
    list(): Promise<Integration[]>
    get(id: string): Promise<Integration>
    // Member-facing: enabled integrations only, secret columns (signing_key) excluded
    listConnectable(): Promise<Integration[]>
    create(data: { name: string; slug: string; description?: string; icon_url?: string | null; api_base_url: string; api_key?: string; app_url?: string | null; signing_key?: string | null; oauth_client_id?: string | null; oauth_trusted?: boolean; auth_mode: Integration['auth_mode']; data_endpoint: string; default_ttl_seconds?: number; created_by: string }): Promise<Integration>
    update(id: string, updates: Partial<Pick<Integration, 'name' | 'description' | 'icon_url' | 'api_base_url' | 'api_key' | 'app_url' | 'signing_key' | 'oauth_client_id' | 'oauth_trusted' | 'auth_mode' | 'data_endpoint' | 'default_ttl_seconds' | 'enabled'>>): Promise<Integration>
    delete(id: string): Promise<void>
    // Admin: manage field schemas
    listFieldSchemas(integrationId: string): Promise<IntegrationFieldSchema[]>
    createFieldSchema(data: { integration_id: string; field_key: string; label: string; field_type: IntegrationFieldSchema['field_type']; default_visibility?: FieldVisibility; sort_order?: number }): Promise<IntegrationFieldSchema>
    updateFieldSchema(id: string, updates: Partial<Pick<IntegrationFieldSchema, 'label' | 'field_type' | 'default_visibility' | 'sort_order'>>): Promise<IntegrationFieldSchema>
    deleteFieldSchema(id: string): Promise<void>
    // User: connect/disconnect integrations
    listUserIntegrations(userId: string): Promise<UserIntegration[]>
    connect(userId: string, integrationId: string, token?: string): Promise<UserIntegration>
    disconnect(userId: string, integrationId: string): Promise<void>
    syncData(userIntegrationId: string): Promise<UserIntegration>
    // User: per-field visibility
    getFieldVisibility(userId: string): Promise<UserFieldVisibility[]>
    setFieldVisibility(userId: string, fieldSchemaId: string, visibility: FieldVisibility): Promise<UserFieldVisibility>
    // Space requirements
    listSpaceRequirements(serverId: string): Promise<SpaceIntegrationRequirement[]>
    setSpaceRequirement(data: { server_id: string; integration_id: string; field_key: string; required: boolean }): Promise<SpaceIntegrationRequirement>
    removeSpaceRequirement(id: string): Promise<void>
    // Profile display: resolved integration data respecting visibility
    getPublicUserData(userId: string): Promise<PublicIntegrationData[]>
  }
  bridge: {
    validate(token: string): Promise<AuthBridgeResult>
    completeRegistration(data: { temp_token: string; username: string }): Promise<{ session: { access_token: string; refresh_token: string }; external_user_id: string }>
  }
}

export interface PublicIntegrationData {
  integration: Integration
  fields: Array<IntegrationFieldSchema & { value: unknown; visibility: FieldVisibility }>
}
