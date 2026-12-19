import type { SourceInfo, TrackRequest } from './index.ts'

export type PlatformPermission =
  | 'library.playlists' | 'library.recommendations' | 'library.favorites' | 'library.daily'
  | 'search.tracks' | 'search.artists' | 'track.actions'
  | 'audio.resolve' | 'catalog.fetch' | 'artwork.fetch' | 'ui.extend'

export interface PlatformIdentity {
  /** One to three uppercase ASCII letters or digits. Always available as a fallback. */
  readonly badge: string
  /** #RRGGBB */
  readonly color: string
  /** Standard Base64 of a static square PNG (16–256 px, up to 12 KiB). */
  readonly iconPng?: string
  /** These actions only receive IDs from this platform's own tracks. */
  readonly actions?: readonly { readonly id: string, readonly title: string }[]
}

export type ContributionIcon =
  | 'album' | 'artist' | 'music' | 'heart' | 'playlist' | 'history' | 'search'
  | 'queue' | 'play' | 'shuffle' | 'star' | 'clock' | 'copy' | 'sparkles'
  | 'radio' | 'next' | 'folder'

type WorkspaceNavigation =
  | 'open.albums' | 'open.artists' | 'open.queue' | 'open.player' | 'play.shuffle'

export type NavigationCommand = WorkspaceNavigation
  | 'open.platformPlaylists' | 'open.platformFavorites'

export type TrackCommand =
  | 'copy.title' | 'copy.artist' | 'copy.track'
  | 'search.artist' | 'search.title' | 'search.album'

type Builtin =
  | { readonly slot: 'navigation', readonly id: 'library' | 'favorites' | 'playlists' | 'history' | 'search' }
  | { readonly slot: 'playlistTabs', readonly id: 'playlists' | 'daily' | 'recommendations' | 'local' }
  | { readonly slot: 'trackMenu', readonly id: 'playNext' | 'addToPlaylist' | 'moveUp' | 'moveDown' }

type Appearance = {
  readonly label: string
  readonly icon: ContributionIcon
  readonly position: number
}

/** A modification must change at least one field. It cannot redefine the command. */
type Modification = Partial<Appearance> & (
  Pick<Appearance, 'label'> | Pick<Appearance, 'icon'> | Pick<Appearance, 'position'>
)

type Addition<Command extends NavigationCommand> = {
  readonly op: 'add'
  readonly id: string
  readonly label: string
  readonly icon: ContributionIcon
  readonly position?: number
} & (
  | { readonly slot: 'navigation', readonly command: Command }
  | { readonly slot: 'trackMenu', readonly command: TrackCommand }
)

export type Contribution<Command extends NavigationCommand = NavigationCommand> =
  | Addition<Command>
  | (Builtin & { readonly op: 'modify', readonly command?: never } & Modification)
  | (Builtin & {
      readonly op: 'remove'
      readonly label?: never
      readonly icon?: never
      readonly position?: never
      readonly command?: never
    })

export interface PlatformInfo extends SourceInfo {
  readonly platform: PlatformIdentity
  readonly permissions: readonly PlatformPermission[]
  readonly contributes?: readonly Contribution[]
}

export interface WorkspaceInfo extends Pick<SourceInfo, 'id' | 'name' | 'version'> {
  readonly contributes: readonly Contribution<WorkspaceNavigation>[]
}

export interface CatalogItem {
  readonly id: string
  readonly name: string
  /** Artist credits for a track, descriptive text for playlists and artists. */
  readonly subtitle?: string
  readonly album?: string
  readonly durationMs?: number
  readonly coverUrl?: string
}

export interface CatalogPage {
  readonly items: readonly CatalogItem[]
  readonly nextOffset?: number | null
  readonly personalized?: boolean
}

type PlaylistSection = 'playlists' | 'recommendations'

export type CatalogRequest = {
  readonly offset: number
  readonly limit: number
  /** The host can perform one approved HTTPS GET. Parse the returned JSON here. */
  readonly response?: string
} & (
  | { readonly operation: PlaylistSection | 'favorites' | 'daily' }
  | { readonly operation: 'tracks', readonly section: PlaylistSection, readonly playlistId: string }
  | { readonly operation: 'search' | 'artists', readonly query: string }
  | { readonly operation: 'action', readonly trackId: string, readonly actionId: string }
)

export type PlatformRequest = CatalogRequest | (TrackRequest & { readonly operation: 'resolve' })
export type CatalogResult = CatalogPage | { readonly url: string }
export type PlatformHandler = (request: PlatformRequest) => CatalogResult | string

export interface PlatformPackage {
  readonly manifest: PlatformInfo & { readonly apiVersion: 2 }
  readonly code: string
}

export interface WorkspacePackage {
  readonly manifest: WorkspaceInfo & {
    readonly apiVersion: 2
    readonly hosts: readonly []
    readonly permissions: readonly ['ui.extend']
  }
  readonly code: ''
}

/** Keep constants and helpers inside this function. Each invocation runs in a fresh worker. */
export function packagePlatform(info: PlatformInfo, handler: PlatformHandler): string {
  const pkg: PlatformPackage = {
    manifest: { ...info, apiVersion: 2 },
    code: Function.prototype.toString.call(handler),
  }
  return JSON.stringify(pkg, null, 2)
}

/** A workspace extension is data only, with no JS or network access. */
export function packageWorkspace({ id, name, version, contributes }: WorkspaceInfo): string {
  const pkg: WorkspacePackage = {
    manifest: { apiVersion: 2, id, name, version, hosts: [], permissions: ['ui.extend'], contributes },
    code: '',
  }
  return JSON.stringify(pkg, null, 2)
}
