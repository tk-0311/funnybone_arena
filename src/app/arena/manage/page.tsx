import { headers } from 'next/headers'
import { redirect } from 'next/navigation'
import { chucklesomeArenaUrl } from '@/lib/arena/management-url'

export const dynamic = 'force-dynamic'

export default async function Page() {
  const requestHeaders = await headers()
  redirect(
    chucklesomeArenaUrl({
      chucklesomeUrl: process.env.CHUCKLESOME_URL,
      host: requestHeaders.get('host'),
      environment: process.env.NEXT_PUBLIC_ENVIRONMENT,
      nodeEnv: process.env.NODE_ENV,
    })
  )
}
