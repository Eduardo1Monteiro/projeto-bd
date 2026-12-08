import fastify, { type FastifyError, type FastifyInstance, type FastifyReply } from 'fastify'
import { DatabaseError, type Pool } from 'pg'
import { createRepository, type PrimaryKey, type WriteFields } from './repository.js'
import { resources, type Resource } from './resources.js'

function registerCrudRoutes(app: FastifyInstance, pool: Pool, resource: Resource) {
  const repository = createRepository(pool, resource)
  const itemPath = `${resource.path}/${resource.keys.map((key) => `:${key}`).join('/')}`
  const params = {
    type: 'object',
    required: resource.keys,
    properties: Object.fromEntries(resource.keys.map((key) => {
      const field = resource.fields[key]
      return [key, field.paramSchema ?? field.schema]
    })),
  }
  const writeBody = {
    type: 'object',
    additionalProperties: false,
    minProperties: 1,
    properties: Object.fromEntries(
      Object.entries(resource.fields)
        .filter(([, field]) => !field.generated)
        .map(([name, field]) => [name, field.schema]),
    ),
  }

  app.get(resource.path, () => repository.list())

  app.get<{ Params: PrimaryKey }>(itemPath, { schema: { params } }, async (request, reply) => {
    return sendRecord(reply, await repository.findByKey(request.params))
  })

  app.post<{ Body: WriteFields }>(
    resource.path,
    { schema: { body: { ...writeBody, required: resource.required } } },
    async (request, reply) => {
      const record = await repository.create(request.body)
      const path = resource.keys.map((key) => encodeURIComponent(record[key])).join('/')
      return reply.code(201).header('Location', `${resource.path}/${path}`).send(record)
    },
  )

  app.patch<{ Params: PrimaryKey; Body: WriteFields }>(
    itemPath,
    { schema: { params, body: writeBody } },
    async (request, reply) => {
      return sendRecord(reply, await repository.update(request.params, request.body))
    },
  )

  app.delete<{ Params: PrimaryKey }>(itemPath, { schema: { params } }, async (request, reply) => {
    return sendRecord(reply, await repository.remove(request.params))
  })
}

function sendRecord(reply: FastifyReply, record: object | undefined) {
  if (!record) {
    return reply.code(404).send({ message: 'Registro não encontrado.' })
  }
  return reply.send(record)
}

export function buildApp(pool: Pool) {
  const app = fastify({
    logger: true,
    logController: new fastify.LogController({ disableRequestLogging: true }),
    ajv: {
      customOptions: { removeAdditional: false, coerceTypes: false },
    },
  })

  app.setErrorHandler<FastifyError>((error, request, reply) => {
    if (error instanceof DatabaseError) {
      if (error.code === '23505' || error.code === '23503') {
        const message = error.code === '23505'
          ? 'Já existe um registro com essa chave ou valor único.'
          : 'A operação viola uma referência entre registros.'
        return reply.code(409).send({ message })
      }
      if (error.code?.startsWith('22') || error.code === '23502' || error.code === '23514') {
        return reply.code(400).send({ message: 'Dados inválidos para o esquema universidade.' })
      }
    }

    if (error.statusCode && error.statusCode >= 400 && error.statusCode < 500) {
      return reply.code(error.statusCode).send({ message: error.message })
    }

    request.log.error({ code: error.code }, 'Falha na operação')
    return reply.code(500).send({ message: 'Erro interno ao processar a operação.' })
  })

  for (const resource of resources) {
    registerCrudRoutes(app, pool, resource)
  }

  app.addHook('onClose', async () => {
    await pool.end()
  })
  return app
}
