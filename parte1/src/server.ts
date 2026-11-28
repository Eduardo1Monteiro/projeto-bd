import { readFileSync } from 'node:fs'
import { Pool } from 'pg'
import { buildApp } from './app.js'

function createPool() {
  const rootCertificate = process.env.PGSSLROOTCERT
  if (process.env.PGSSLMODE === 'verify-full' && !rootCertificate) {
    throw new Error('Informe PGSSLROOTCERT para verificar o certificado do PostgreSQL.')
  }

  return new Pool({
    ...(rootCertificate && { ssl: { ca: readFileSync(rootCertificate), rejectUnauthorized: true } }),
    connectionTimeoutMillis: 5_000,
    options: '-c DateStyle=ISO,YMD',
  })
}

async function startServer() {
  const pool = createPool()
  const app = buildApp(pool)
  pool.on('error', (error) => app.log.error({ name: error.name }, 'Conexão inativa encerrada'))

  try {
    await pool.query('SELECT 1')
    await app.listen({
      host: process.env.HOST ?? '127.0.0.1',
      port: Number(process.env.PORT ?? 3000),
    })
  } catch (error) {
    await app.close()
    throw error
  }

  const stopServer = () => {
    app.close().catch((error: unknown) => {
      app.log.error(error, 'Falha ao fechar a aplicação')
      process.exitCode = 1
    })
  }

  process.once('SIGINT', stopServer)
  process.once('SIGTERM', stopServer)
}

startServer().catch((error: unknown) => {
  console.error(error instanceof Error ? error.message : 'Falha ao iniciar a aplicação.')
  process.exitCode = 1
})
