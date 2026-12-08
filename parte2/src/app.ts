import fastify, { type FastifyInstance, type FastifyReply } from 'fastify'
import { MongoServerError, type Db, type MongoClient } from 'mongodb'
import { ReferenceConflict } from './database.js'
import { cpfPattern, models, requiredFields, type Field } from './model.js'
import { createStore } from './store.js'

const resources = {
  usuario: '/usuarios',
  estudante: '/estudantes',
  vinculo: '/vinculos',
  curso: '/cursos',
}

function requestField(field: Field, required: boolean, minLength?: number) {
  const types = { text: 'string', cpf: 'string', date: 'string', int: 'integer', number: 'number', contacts: 'array' }
  return {
    type: types[field.kind],
    nullable: !required,
    ...(minLength !== undefined && { minLength }),
    ...(field.maxLength !== undefined && { maxLength: field.maxLength }),
    ...(field.values && { enum: required ? field.values : [...field.values, null] }),
    ...(field.min !== undefined && { minimum: field.min }),
    ...(field.max !== undefined && { maximum: field.max }),
    ...(field.kind === 'cpf' && { pattern: cpfPattern }),
    ...(field.kind === 'date' && { format: 'date' }),
    ...(field.kind === 'contacts' && { items: { type: 'string', nullable: true } }),
  }
}

function sendRecord(reply: FastifyReply, record: object | null) {
  return record ? reply.send(record) : reply.code(404).send({ message: 'Registro não encontrado.' })
}

function registerCrudRoutes(app: FastifyInstance, client: MongoClient, database: Db, name: string, path: string) {
  const model = models[name]
  const key = model.key[0]
  const required = requiredFields(model)
  const keyField = model.fields[key]
  const keySchema = keyField.kind === 'int'
    ? { type: 'string', pattern: '^-?[0-9]{1,10}$' }
    : requestField(keyField, true, 1)
  const store = createStore(client, database, name)
  const itemPath = `${path}/:${key}`
  const params = {
    type: 'object',
    required: [key],
    properties: { [key]: keySchema },
  }
  const body = {
    type: 'object',
    additionalProperties: false,
    properties: Object.fromEntries(
      Object.entries(model.fields)
        .filter(([field]) => field !== model.sequence)
        .map(([field, definition]) => [
          field, requestField(definition, required.has(field), field === key ? 1 : undefined),
        ]),
    ),
  }

  type KeyParams = Record<string, string>
  type Body = Record<string, unknown>

  function itemKey(rawKey: string) {
    if (keyField.kind !== 'int') return rawKey
    const value = Number(rawKey)
    if (value < (keyField.min ?? -Infinity) || value > (keyField.max ?? Infinity)) {
      throw Object.assign(new Error('Identificador fora do intervalo.'), { statusCode: 400 })
    }
    return rawKey
  }

  app.get(path, () => store.list())
  app.get<{ Params: KeyParams }>(itemPath, { schema: { params } }, async (request, reply) =>
    sendRecord(reply, await store.findByKey(itemKey(request.params[key]))),
  )
  app.post<{ Body: Body }>(
    path,
    { schema: { body: { ...body, required: [...required].filter((field) => field !== model.sequence) } } },
    async (request, reply) => {
      const record = await store.create(request.body)
      const location = `${path}/${encodeURIComponent(String(record[key]))}`
      return reply.code(201).header('Location', location).send(record)
    },
  )
  app.patch<{ Params: KeyParams; Body: Body }>(
    itemPath, { schema: { params, body: { ...body, minProperties: 1 } } }, async (request, reply) =>
      sendRecord(reply, await store.update(itemKey(request.params[key]), request.body)),
  )
  app.delete<{ Params: KeyParams }>(itemPath, { schema: { params } }, async (request, reply) =>
    sendRecord(reply, await store.remove(itemKey(request.params[key]))),
  )
}

export function buildApp(client: MongoClient, database: Db) {
  const app = fastify({
    logger: true,
    logController: new fastify.LogController({ disableRequestLogging: true }),
    ajv: { customOptions: { removeAdditional: false, coerceTypes: false } },
  })

  app.setErrorHandler((error, request, reply) => {
    if (error instanceof ReferenceConflict) {
      return reply.code(409).send({ message: error.message })
    }
    if (error instanceof MongoServerError) {
      if (error.code === 11000) {
        return reply.code(409).send({ message: 'Já existe um registro com essa chave ou valor único.' })
      }
      if (error.code === 121) {
        return reply.code(400).send({ message: 'Dados inválidos para o esquema universidade.' })
      }
    }
    if (error instanceof Error && 'statusCode' in error && typeof error.statusCode === 'number'
      && error.statusCode >= 400 && error.statusCode < 500) {
      return reply.code(error.statusCode).send({ message: error.message })
    }

    request.log.error({ name: error instanceof Error ? error.name : undefined }, 'Falha na operação')
    return reply.code(500).send({ message: 'Erro interno ao processar a operação.' })
  })

  for (const [name, path] of Object.entries(resources)) {
    registerCrudRoutes(app, client, database, name, path)
  }

  app.addHook('onClose', async () => {
    await client.close()
  })
  return app
}
