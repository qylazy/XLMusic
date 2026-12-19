import { createPrivateKey, createPublicKey, sign } from 'node:crypto'
import { readFileSync } from 'node:fs'

export function signSource(payload, key) {
  if (key.asymmetricKeyType !== 'ed25519') {
    throw new Error('An Ed25519 private key is required')
  }
  const { x: publicKey } = createPublicKey(key).export({ format: 'jwk' })
  const message = Buffer.from('XLMusic/source-plugin/v1\n' + payload, 'utf8')
  return JSON.stringify({
    payload,
    signature: {
      publicKey: Buffer.from(publicKey, 'base64url').toString('base64'),
      value: sign(null, message, key).toString('base64'),
    },
  }, null, 2)
}

if (import.meta.main) {
  const [sourceFile, keyFile] = process.argv.slice(2)
  if (process.argv.length !== 4) {
    console.error('Usage: node sign-source.mjs <unsigned.xlplugin> <private.pem>')
    process.exitCode = 1
  } else {
    const payload = new TextDecoder('utf-8', { fatal: true }).decode(readFileSync(sourceFile))
    const key = createPrivateKey(readFileSync(keyFile))
    console.log(signSource(payload, key))
  }
}
