import { ArenaPage } from '@/components/arena/arena-page'

export const dynamic = 'force-dynamic'

export default async function Page({ params }: { params: Promise<{ roundId: string }> }) {
  const { roundId } = await params
  return <ArenaPage roundId={roundId} results />
}
