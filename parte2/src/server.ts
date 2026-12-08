import { buildApp } from './app.js'
import { isSeeded, openDatabase } from './database.js'

async function startServer() {
  const { client, database } = openDatabase()
  const app = buildApp(client, database)

  try {
    if (!await isSeeded(database)) {
      throw new Error('Execute npm --prefix parte2 run setup antes de iniciar.')
    }
    await app.listen({
      host: process.env.HOST ?? '127.0.0.1',
      port: Number(process.env.PORT ?? 3001),
    })
  } catch (error) {
    await app.close()
    throw error
  }

  function stopServer() {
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
