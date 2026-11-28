import { readFile } from 'node:fs/promises'
import { type Document } from 'mongodb'
import { createSchema, isSeeded, markSeeded, openDatabase, validateReferences, writeTransaction } from './database.js'
import { models, toStoredValue } from './model.js'

async function setupDatabase() {
  const seedFile = new URL('../data/universidade.json', import.meta.url)
  const seed = JSON.parse(await readFile(seedFile, 'utf8')) as Record<string, Document[]>
  const { client, database } = openDatabase()

  try {
    await createSchema(database)
    const loaded = await writeTransaction(client, database, async (session) => {
      if (await isSeeded(database, session)) return null

      const collections = Object.entries(models).map(([name, model]) => ({
        name,
        model,
        records: seed[name].map((row) => Object.fromEntries(
          Object.entries(row).map(([field, value]) => [field, toStoredValue(model.fields[field], value)]),
        )),
      }))

      let count = 0
      const sequences: Record<string, number> = {}
      for (const { name, model, records } of collections) {
        if (records.length) await database.collection(name).insertMany(records, { session })
        const sequence = model.sequence
        if (sequence) {
          sequences[sequence] = records.reduce(
            (max, record) => Math.max(max, Number(record[sequence])), 0,
          )
        }
        count += records.length
      }

      for (const { name, records } of collections) {
        for (const record of records) {
          await validateReferences(database, name, record, session)
        }
      }
      await markSeeded(database, sequences, session)
      return count
    })

    console.log(loaded === null
      ? 'Dados originais já carregados.'
      : `${loaded} registros importados nas ${Object.keys(models).length} coleções.`)
  } finally {
    await client.close()
  }
}

setupDatabase().catch((error: unknown) => {
  console.error(error instanceof Error ? error.message : 'Falha na carga inicial.')
  process.exitCode = 1
})
