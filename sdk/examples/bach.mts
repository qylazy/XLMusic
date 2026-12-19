import { packageSource } from '../typescript/index.ts'

// Recording by Chris / Fopseh, CC0. The resolver deliberately sends no query
// parameters to Wikimedia and only recognizes this one public-domain track.
console.log(packageSource({
  id: 'org.xlmusic.bach',
  name: '巴赫前奏曲 · CC0',
  version: '1.0.0',
  hosts: ['upload.wikimedia.org'],
}, ({ title, artist }) => {
  const titles = ['bwv 1007', 'prelude', '巴赫前奏曲']
  const artists = ['', 'chris', 'bach', 'j.s. bach', '巴赫']
  if (!titles.includes(title.trim().toLowerCase()) || !artists.includes(artist.trim().toLowerCase())) {
    throw new Error('Unknown track')
  }
  return 'https://upload.wikimedia.org/wikipedia/commons/a/a7/Bach_Cello_Suite_1_Prelude_(BWV_1007)_Played_by_Chris.ogg'
}))
