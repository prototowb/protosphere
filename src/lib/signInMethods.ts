import type { SignInMethods } from '@/lib/backend/types'

/** The part of Supabase Auth's public settings (`/auth/v1/settings`) used here. */
interface AuthSettings {
  external?: Record<string, boolean | undefined>
  disable_signup?: boolean
  mailer_autoconfirm?: boolean
}

/**
 * What an instance offers, from its Auth settings.
 *
 * Email sign-up needs a confirmation mail, and the settings don't say whether
 * the instance can send mail to everybody (without SMTP, Supabase only writes
 * to the project's own team). So it is offered if addresses aren't confirmed
 * at all, or if the instance says that its mail works: `sendsMail`, from
 * VITE_EMAIL_SIGN_UP.
 */
export function signInMethodsFromSettings(settings: AuthSettings, sendsMail: boolean): SignInMethods {
  const on = settings.external ?? {}
  return {
    github: on.github === true,
    google: on.google === true,
    emailSignUp: on.email === true && !settings.disable_signup && (settings.mailer_autoconfirm === true || sendsMail),
  }
}
