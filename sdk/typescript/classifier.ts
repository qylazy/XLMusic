import type { SourceInfo } from './index.ts'
import type { ContributionIcon } from './platform.ts'

export interface ClassifierInfo extends Pick<SourceInfo, 'id' | 'name' | 'version'> {
  /** The only navigation entry for this classifier. */
  readonly entry: {
    readonly id: string
    readonly label: string
    readonly icon: ContributionIcon
    readonly position?: number
  }
}

export interface ClassifierMode {
  /** Unique local ID. Titles and labels are nonempty and at most 16 characters. */
  readonly id: string
  readonly title: string
  /** Two to sixteen unique labels. Use null for uncertainty in the result. */
  readonly labels: readonly string[]
}

/** Only these three metadata fields are available. Each is at most 256 UTF-8 bytes. */
export interface ClassifierTrack {
  readonly title: string
  readonly artist: string
  readonly album: string
}

export type ClassifierLabels = readonly (string | null)[]
export type ClassifierRequest =
  | { readonly operation: 'describe' }
  | {
      readonly operation: 'classify'
      readonly mode: string
      /** One to twenty-four tracks in source order. */
      readonly tracks: readonly ClassifierTrack[]
      /** Optional validated model suggestions, in the same order. */
      readonly predictions?: ClassifierLabels
    }

export type ClassifierResult =
  | { readonly modes: readonly ClassifierMode[] }
  | { readonly labels: ClassifierLabels }

export type ClassifierHandler = (request: ClassifierRequest) => ClassifierResult

const permissions = ['ui.extend', 'library.metadata', 'ai.classify', 'playlists.create'] as const
export type ClassifierPermission = typeof permissions[number]

export interface ClassifierPackage {
  readonly manifest: Pick<ClassifierInfo, 'id' | 'name' | 'version'> & {
    readonly apiVersion: 2
    readonly hosts: readonly []
    readonly permissions: typeof permissions
    readonly contributes: readonly [ClassifierInfo['entry'] & {
      readonly slot: 'navigation'
      readonly op: 'add'
      readonly command: 'open.classifier'
    }]
  }
  readonly code: string
}

/** The host owns AI requests and playlist creation. No plugin network grants. */
export function packageClassifier(
  { id, name, version, entry }: ClassifierInfo,
  handler: ClassifierHandler,
): string {
  const pkg: ClassifierPackage = {
    manifest: {
      apiVersion: 2, id, name, version, hosts: [], permissions,
      contributes: [{
        slot: 'navigation', op: 'add', id: entry.id, label: entry.label,
        icon: entry.icon, command: 'open.classifier', position: entry.position,
      }],
    },
    code: Function.prototype.toString.call(handler),
  }
  return JSON.stringify(pkg, null, 2)
}
