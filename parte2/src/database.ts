import { MongoClient, MongoServerError, type ClientSession, type Db, type Document } from 'mongodb'
import { bsonFieldSchema, bsonType, models, requiredFields } from './model.js'

export function openDatabase() {
  const client = new MongoClient(
    process.env.MONGODB_URI ?? 'mongodb://127.0.0.1:27017/?replicaSet=rs0',
    { serverSelectionTimeoutMS: 5_000 },
  )
  return { client, database: client.db(process.env.MONGODB_DATABASE ?? 'universidade') }
}

const stateId = 'universidade'

type UniversityState = {
  _id: string
  revision?: number
  seeded: boolean
  sequences?: Record<string, number>
}

function stateCollection(database: Db) {
  return database.collection<UniversityState>('universityState')
}

export async function createSchema(database: Db) {
  for (const [name, model] of Object.entries(models)) {
    const required = requiredFields(model)
    const validator = {
      $jsonSchema: {
        bsonType: 'object',
        required: [...required],
        additionalProperties: false,
        properties: {
          _id: { bsonType: 'objectId' },
          ...Object.fromEntries(
            Object.entries(model.fields).map(([key, field]) => [
              key, bsonFieldSchema(field, required.has(key)),
            ]),
          ),
        },
      },
    }

    try {
      await database.createCollection(name, { validator })
    } catch (error) {
      if (!(error instanceof MongoServerError) || error.code !== 48) throw error
      await database.command({ collMod: name, validator })
    }

    const collection = database.collection(name)
    await collection.createIndex(Object.fromEntries(model.key.map((key) => [key, 1])), {
      unique: true,
      name: 'primaryKey',
    })

    for (const terms of model.unique ?? []) {
      const nullableTerms = terms.filter((term) => !required.has(term))
      const partial = Object.fromEntries(
        nullableTerms.map((term) => [term, { $type: bsonType(model.fields[term]) }]),
      )
      await collection.createIndex(Object.fromEntries(terms.map((key) => [key, 1])), {
        unique: true,
        ...(nullableTerms.length && { partialFilterExpression: partial }),
      })
    }

    for (const reference of model.references ?? []) {
      if (reference.fields.every((field, index) => field === model.key[index])) continue
      await collection.createIndex(Object.fromEntries(reference.fields.map((field) => [field, 1])), {
        name: `ref_${reference.fields.join('_')}`,
      })
    }
  }

  await stateCollection(database).updateOne(
    { _id: stateId }, { $setOnInsert: { seeded: false } }, { upsert: true },
  )
}

export async function isSeeded(database: Db, session?: ClientSession) {
  const state = await stateCollection(database).findOne({ _id: stateId }, { session })
  return state?.seeded === true
}

export async function markSeeded(database: Db, sequences: Record<string, number>, session: ClientSession) {
  await stateCollection(database).updateOne(
    { _id: stateId }, { $set: { seeded: true, sequences } }, { session },
  )
}

export async function nextId(database: Db, name: string, session: ClientSession) {
  const state = await stateCollection(database).findOneAndUpdate(
    { _id: stateId },
    { $inc: { [`sequences.${name}`]: 1 } },
    { session, returnDocument: 'after' },
  )
  const id = state?.sequences?.[name]
  if (id === undefined) throw new Error('Sequência ausente na carga inicial.')
  return id
}

export function writeTransaction<T>(
  client: MongoClient, database: Db, write: (session: ClientSession) => Promise<T>,
) {
  return client.withSession((session) => session.withTransaction(async () => {
    // Writing the same state document serializes reference checks across concurrent transactions.
    const { matchedCount } = await stateCollection(database).updateOne(
      { _id: stateId }, { $inc: { revision: 1 } }, { session },
    )
    if (!matchedCount) throw new Error('Execute o comando setup antes de iniciar.')
    return write(session)
  }, { readConcern: { level: 'snapshot' }, writeConcern: { w: 'majority' } }))
}

export class ReferenceConflict extends Error {}

export async function validateReferences(
  database: Db, collection: string, record: Document, session: ClientSession,
) {
  for (const reference of models[collection].references ?? []) {
    const values = reference.fields.map((field) => record[field])
    if (values.some((value) => value == null)) continue
    const target = Object.fromEntries(reference.targetFields.map((field, index) => [field, values[index]]))
    const match = await database.collection(reference.target).findOne(target, {
      session, projection: { _id: 1 },
    })
    if (!match) throw new ReferenceConflict(`Referência inválida em ${collection}.${reference.fields.join(', ')}.`)
  }
}
