import { packageRecommender } from '../typescript/index.ts'

console.log(packageRecommender({
  id: 'org.xlmusic.sense', name: 'XL Sense', version: '1.0.0',
  entry: { id: 'sense', label: 'XL Sense', icon: 'radio', position: 1 },
}, ({ candidates }) => {
  // Keep the strongest match first. Diversify locally within a short window
  // so a weak match cannot displace a much better one.
  const remaining = candidates.map((_, i) => i)
  const order: number[] = []
  while (remaining.length) {
    const last = order.slice(-2).map(i => candidates[i].artist)
    const explore = order.length % 5 === 4
    const best = candidates[remaining[0]].score
    let index = 0
    let penalty = Infinity
    remaining.slice(0, order.length ? 6 : 1).forEach((id, offset) => {
      const c = candidates[id]
      const cost = offset + Math.max(0, best - c.score) / 100 +
        (last.includes(c.artist) ? 6 : 0) + (c.recent ? 2 : 0) +
        (explore && c.familiar ? 4 : 0)
      if (cost < penalty) { index = offset; penalty = cost }
    })
    order.push(remaining.splice(index, 1)[0])
  }
  return { order }
}))
