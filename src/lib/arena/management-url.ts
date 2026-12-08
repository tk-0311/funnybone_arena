type ManagementUrlOptions = {
  chucklesomeUrl?: string
  host?: string | null
  environment?: string
  nodeEnv?: string
}

export function chucklesomeArenaUrl({
  chucklesomeUrl,
  host,
  environment,
  nodeEnv,
}: ManagementUrlOptions) {
  if (chucklesomeUrl?.trim()) {
    const url = new URL('/arena', chucklesomeUrl.trim())
    if (!['http:', 'https:'].includes(url.protocol)) {
      throw new Error('CHUCKLESOME_URL must be an HTTP or HTTPS app URL.')
    }
    return url.toString()
  }

  let hostname = ''
  try {
    hostname = new URL(`http://${host ?? ''}`).hostname.toLowerCase()
  } catch {
    // A missing/invalid host falls back to the deployment environment below.
  }
  if (
    ['localhost', '127.0.0.1', '[::1]'].includes(hostname) ||
    hostname.endsWith('.localhost')
  )
    return 'http://localhost:3002/arena'
  if (
    hostname === 'almostcrackd.ai' ||
    hostname.endsWith('.almostcrackd.ai') ||
    hostname === 'slightlyhumorous.org' ||
    hostname.endsWith('.slightlyhumorous.org')
  )
    return 'https://admin.almostcrackd.ai/arena'
  if (hostname === 'crackd.ai' || hostname.endsWith('.crackd.ai'))
    return 'https://admin.crackd.ai/arena'

  if (nodeEnv === 'development') return 'http://localhost:3002/arena'
  const appEnvironment = environment?.trim().toLowerCase()
  return appEnvironment && appEnvironment !== 'production'
    ? 'https://admin.almostcrackd.ai/arena'
    : 'https://admin.crackd.ai/arena'
}
