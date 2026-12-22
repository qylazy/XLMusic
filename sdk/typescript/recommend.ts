import type { ClassifierInfo } from './classifier.ts'

/** Artist groups are numbered anew in every batch. No persistent identifiers. */
export interface RankCandidate {
  readonly score: number
  readonly artist: number
  readonly familiar: boolean
  readonly recent: boolean
}

export function packageRecommender(
  { id, name, version, entry }: ClassifierInfo,
  handler: (input: { operation: 'rank', candidates: readonly RankCandidate[] }) =>
    { order: readonly number[] },
): string {
  return JSON.stringify({
    manifest: {
      apiVersion: 2, id, name, version, hosts: [],
      permissions: ['ui.extend', 'recommend.rank'],
      contributes: [{ slot: 'navigation', op: 'add', ...entry, command: 'open.sense' }],
    },
    code: Function.prototype.toString.call(handler),
  }, null, 2)
}
