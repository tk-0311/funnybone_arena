import { Check, Crown } from 'lucide-react'
import type { ArenaChoice, ArenaEntry } from '@/lib/arena/types'
import styles from './arena-picks-bracket.module.css'

const rounds = [
  { title: 'Quarterfinals', context: 'Same photo', positions: [1, 2, 3, 4] },
  { title: 'Semifinals', context: 'Different photos', positions: [5, 6] },
  { title: 'Final', context: 'Different photos', positions: [7] },
]

export function ArenaPicksBracket({
  entries,
  choices,
  contentIsNA = false,
}: {
  entries: ArenaEntry[]
  choices: ArenaChoice[]
  contentIsNA?: boolean
}) {
  const byId = new Map(entries.map((entry) => [entry.id, entry]))
  return (
    <details className="mt-7 border-t pt-4">
      <summary className="cursor-pointer py-2 text-sm text-primary">Your seven picks</summary>
      <p className="mb-5 mt-2 text-xs text-muted-foreground">
        Your path to a champion · Selected memes are marked with a check.
      </p>
      <div className={styles.bracket} aria-label="Your tournament bracket">
        {rounds.map((round) => (
          <section key={round.title} className={styles.round} aria-label={round.title}>
            <h3 className="mb-4 text-sm font-medium">
              {round.title}
              <span className="mt-1 block text-xs font-normal text-muted-foreground">
                {round.context}
              </span>
            </h3>
            <ol
              className={styles.matches}
              style={{ gridTemplateRows: `repeat(${round.positions.length}, 1fr)` }}
            >
              {round.positions.map((position, index) => {
                const choice = choices.find((pick) => pick.position === position)
                if (!choice) return null
                const label =
                  position === 7
                    ? 'Final'
                    : `${position <= 4 ? 'Quarterfinal' : 'Semifinal'} ${index + 1}`
                return (
                  <li key={position} className={styles.slot}>
                    <div className={styles.match}>
                      <p className="border-b px-3 py-2 text-xs text-muted-foreground">{label}</p>
                      <ul aria-label={`${label} contenders`}>
                        {[choice.entryA, choice.entryB].map((id) => {
                          const entry = byId.get(id)
                          const selected = id === choice.selectedEntryId
                          return (
                            <li key={id} className={styles.contender} data-selected={selected}>
                              {selected && <Check className={styles.check} aria-hidden="true" />}
                              {selected && <span className="sr-only">Selected: </span>}
                              <span>
                                {contentIsNA || entry?.visible === false
                                  ? 'Deleted'
                                  : (entry?.caption ?? 'Meme unavailable')}
                              </span>
                            </li>
                          )
                        })}
                      </ul>
                      {position === 7 && (
                        <p
                          className={`flex items-center gap-2 border-t px-3 py-2
                            text-xs text-primary`}
                        >
                          <Crown className="h-3 w-3 shrink-0" aria-hidden="true" />
                          Your champion
                        </p>
                      )}
                    </div>
                  </li>
                )
              })}
            </ol>
          </section>
        ))}
      </div>
    </details>
  )
}
