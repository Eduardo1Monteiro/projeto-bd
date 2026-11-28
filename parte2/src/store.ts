import type { ClientSession, Db, Document, MongoClient } from 'mongodb'
import { nextId, ReferenceConflict, validateReferences, writeTransaction } from './database.js'
import { models, toStoredValue } from './model.js'

type Body = Record<string, unknown>

export function createStore(client: MongoClient, database: Db, name: string) {
  const collection = database.collection(name)
  const model = models[name]
  const key = model.key[0]
  const incoming = Object.entries(models).flatMap(([collectionName, source]) =>
    (source.references ?? [])
      .filter((reference) => reference.target === name)
      .map((reference) => ({ collectionName, reference })),
  )

  const projection = { _id: 0, ...(name === 'usuario' && { senha: 0 }) }

  function publicRecord(record: Document) {
    return Object.fromEntries(Object.keys(model.fields)
      .filter((field) => field !== 'senha')
      .map((field) => {
        const value: unknown = record[field]
        return [field, value instanceof Date ? value.toISOString().slice(0, 10) : value ?? null]
      }),
    )
  }

  function storedFields(body: Body) {
    return Object.fromEntries(
      Object.entries(model.fields)
        .filter(([field]) => field !== model.sequence && Object.hasOwn(body, field))
        .map(([field, definition]) => [field, toStoredValue(definition, body[field])]),
    )
  }

  function keyFilter(rawKey: string) {
    const value = model.fields[key].kind === 'int' ? Number(rawKey) : rawKey
    return { [key]: toStoredValue(model.fields[key], value) }
  }

  async function applyIncomingReferences(before: Document, after: Document | null, session: ClientSession) {
    for (const { collectionName, reference } of incoming) {
      if (after && reference.targetFields.every((field) => before[field] === after[field])) continue

      const related = database.collection(collectionName)
      const filter = Object.fromEntries(reference.fields.map(
        (field, index) => [field, before[reference.targetFields[index]]],
      ))

      if (!after && reference.onDelete === 'cascade') {
        await related.deleteMany(filter, { session })
      } else if (!after && reference.onDelete === 'restrict') {
        if (await related.findOne(filter, { session, projection: { _id: 1 } })) {
          throw new ReferenceConflict(`O registro está referenciado em ${collectionName}.`)
        }
      } else {
        const changes = Object.fromEntries(reference.fields.map(
          (field, index) => [field, after ? after[reference.targetFields[index]] : null],
        ))
        await related.updateMany(filter, { $set: changes }, { session })
      }
    }
  }

  async function list() {
    const records = await collection.find({}, { projection }).sort({ [key]: 1 }).toArray()
    return records.map(publicRecord)
  }

  async function findByKey(rawKey: string) {
    const record = await collection.findOne(keyFilter(rawKey), { projection })
    return record && publicRecord(record)
  }

  async function create(body: Body) {
    return writeTransaction(client, database, async (session) => {
      const record: Document = {
        ...Object.fromEntries(Object.keys(model.fields).map((field) => [field, null])),
        ...storedFields(body),
      }
      if (model.sequence) record[model.sequence] = await nextId(database, model.sequence, session)

      await validateReferences(database, name, record, session)
      await collection.insertOne(record, { session })
      return publicRecord(record)
    })
  }

  async function update(rawKey: string, body: Body) {
    return writeTransaction(client, database, async (session) => {
      const filter = keyFilter(rawKey)
      const before = await collection.findOne(filter, { session, projection })
      if (!before) return null

      const changes = storedFields(body)
      const after = { ...before, ...changes }
      await validateReferences(database, name, after, session)
      await collection.updateOne(filter, { $set: changes }, { session })
      await applyIncomingReferences(before, after, session)
      return publicRecord(after)
    })
  }

  async function remove(rawKey: string) {
    return writeTransaction(client, database, async (session) => {
      const filter = keyFilter(rawKey)
      const record = await collection.findOne(filter, { session, projection })
      if (!record) return null

      await applyIncomingReferences(record, null, session)
      await collection.deleteOne(filter, { session })
      return publicRecord(record)
    })
  }

  return { list, findByKey, create, update, remove }
}
