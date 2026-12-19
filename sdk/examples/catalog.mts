import { packagePlatform } from '../typescript/index.ts'

// Adapt a public JSON feed. Replace both occurrences of the reserved example
// domain with your approved provider before exporting a real plugin.
console.log(packagePlatform({
  id: 'org.xlmusic.feed',
  name: '公开目录适配示例',
  version: '1.0.0',
  hosts: ['music.example.org'],
  permissions: ['search.tracks', 'catalog.fetch'],
  platform: { badge: 'DB', color: '#156B85' },
}, request => {
  if (request.operation !== 'search') throw new Error('Unknown operation')
  if (request.response === undefined) {
    const query = encodeURIComponent(request.query)
    const url = 'https://music.example.org/tracks?q=' + query +
      '&offset=' + request.offset + '&limit=' + request.limit
    return { url }
  }

  // Only expose the fields the player needs. The worker checks the resulting
  // page again, including the cursor, lengths and item count.
  const feed = JSON.parse(request.response)
  if (!Array.isArray(feed?.songs) || typeof feed.hasMore !== 'boolean') {
    throw new Error('Invalid catalog')
  }
  const items = []
  for (const song of feed.songs) {
    if (typeof song?.key !== 'string' || typeof song.title !== 'string' ||
        typeof song.artist !== 'string') throw new Error('Invalid song')
    items.push({ id: song.key, name: song.title, subtitle: song.artist })
  }
  const next = request.offset + items.length
  const more = feed.hasMore && items.length > 0 && next <= 10000
  return { items, nextOffset: more ? next : null }
}))
