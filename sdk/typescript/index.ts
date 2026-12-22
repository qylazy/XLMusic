/** Metadata shown before the user grants access to the listed audio origins. */
export interface SourceInfo {
  readonly id: string
  readonly name: string
  readonly version: string
  readonly hosts: readonly string[]
  readonly qualities?: readonly string[]
}

export interface TrackRequest {
  readonly title: string
  readonly artist: string
  readonly quality: string
  readonly trackId?: string
}

export type Resolve = (request: TrackRequest) => string

export interface SourcePackage {
  readonly manifest: SourceInfo & {
    readonly apiVersion: 1
    readonly permissions: readonly ['audio.resolve']
  }
  readonly code: string
}

/**
 * Build-time helper for a standalone arrow or function expression.
 * The serialized function has no access to imports, captured variables or Node.
 * Validation and permission checks belong to the Rust host.
 */
export function packageSource(info: SourceInfo, resolve: Resolve): string {
  const source: SourcePackage = {
    manifest: { ...info, apiVersion: 1, permissions: ['audio.resolve'] },
    code: Function.prototype.toString.call(resolve),
  }
  return JSON.stringify(source, null, 2)
}

export * from './platform.ts'
export * from './classifier.ts'
export * from './recommend.ts'
