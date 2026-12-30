import { onMounted, ref } from 'vue'
import { backend, isLocalMode } from '@/lib/backend'
import type { SignInMethods } from '@/lib/backend/types'

/** Which ways of signing in to show; what every hosted instance has until the answer is here. */
export function useSignInMethods() {
  const methods = ref<SignInMethods>({ github: !isLocalMode, google: false, emailSignUp: isLocalMode })

  onMounted(async () => {
    if (!isLocalMode) methods.value = await backend.auth.signInMethods()
  })

  return { methods }
}
