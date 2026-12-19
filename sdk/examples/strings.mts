import { packagePlatform } from '../typescript/index.ts'

// Single-recording example. All catalog operations run offline. Only playback
// uses the CC0 recording by Chris, published by Fopseh on Wikimedia Commons.
console.log(packagePlatform({
  id: 'org.xlmusic.strings',
  name: '弦音示例',
  version: '1.0.0',
  hosts: ['upload.wikimedia.org'],
  permissions: [
    'library.playlists', 'library.recommendations', 'library.favorites', 'library.daily',
    'search.tracks', 'search.artists', 'track.actions', 'audio.resolve',
  ],
  qualities: ['standard'],
  platform: {
    badge: 'ST',
    color: '#5166BD',
    actions: [{ id: 'performer', title: '同一演奏者' }],
  },
}, request => {
  const piece = {
    id: 'bwv1007-prelude-chris',
    name: '前奏曲 · BWV 1007',
    subtitle: 'Chris',
    album: '第一号大提琴组曲',
  }
  if (request.operation === 'resolve') {
    const matches = request.trackId === undefined
      ? request.title === piece.name && request.artist === piece.subtitle
      : request.trackId === piece.id
    if (!matches || request.quality !== 'standard') throw new Error('Unknown recording')
    return 'https://upload.wikimedia.org/wikipedia/commons/a/a7/Bach_Cello_Suite_1_Prelude_(BWV_1007)_Played_by_Chris.ogg'
  }

  const playlist = { id: 'cello', name: '大提琴独奏', subtitle: 'Chris · 1 首' }
  const collection = { id: 'baroque', name: '巴洛克精选', subtitle: '巴赫 · 1 首' }
  const artist = { id: 'chris', name: 'Chris', subtitle: '大提琴' }
  if (request.offset > 0) return { items: [] }

  switch (request.operation) {
    case 'playlists':
      return { items: [playlist] }
    case 'recommendations':
      return { items: [collection], personalized: false }
    case 'tracks': {
      const list = request.section === 'playlists' ? playlist : collection
      return { items: request.playlistId === list.id ? [piece] : [] }
    }
    case 'favorites':
    case 'daily':
      return { items: [piece] }
    case 'artists':
    case 'search': {
      const words = request.query.trim().toLowerCase().split(/\s+/)
      const text = [piece.name, piece.subtitle, piece.album, '巴赫 Bach Prelude Cello'].join(' ').toLowerCase()
      const match = words.every(word => word.length > 0 && text.includes(word))
      const item = request.operation === 'artists' ? artist : piece
      return { items: match ? [item] : [] }
    }
    case 'action': {
      const matches = request.actionId === 'performer' && request.trackId === piece.id
      return { items: matches ? [piece] : [] }
    }
  }
}))
