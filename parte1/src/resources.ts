type Field = {
  column: string
  schema: object
  paramSchema?: object
  read?: boolean
  generated?: boolean
  castAsText?: boolean
}

export type Resource = {
  path: string
  table: string
  keys: string[]
  fields: Record<string, Field>
  required: string[]
}

const cpf = { type: 'string', pattern: '^-?[0-9]{1,13}$' }
const registration = { type: 'string', minLength: 1, maxLength: 7 }
const int32 = { type: 'integer', minimum: -2147483648, maximum: 2147483647 }
const int32Param = { type: 'string', pattern: '^-?[0-9]{1,10}$' }
const int16 = { type: 'integer', minimum: -32768, maximum: 32767 }
const date = { type: 'string', format: 'date' }
const contactList = { type: 'array', items: { type: 'string', nullable: true } }

function optional(schema: object) {
  return { ...schema, nullable: true }
}

export const resources: Resource[] = [
  {
    path: '/usuarios',
    table: 'usuario',
    keys: ['cpf'],
    required: ['cpf', 'nome'],
    fields: {
      cpf: { column: 'cpf', schema: cpf, castAsText: true },
      nome: { column: 'nome', schema: { type: 'string', maxLength: 100 } },
      dataNascimento: { column: 'data_nascimento', schema: optional(date), castAsText: true },
      email: { column: 'email', schema: optional(contactList) },
      telefone: { column: 'telefone', schema: optional(contactList) },
      login: { column: 'login', schema: optional({ type: 'string', maxLength: 45 }) },
      senha: { column: 'senha', schema: optional({ type: 'string', maxLength: 32 }), read: false },
    },
  },
  {
    path: '/professores',
    table: 'professor',
    keys: ['matProfessor'],
    required: ['matProfessor'],
    fields: {
      matProfessor: { column: 'mat_professor', schema: registration },
      cpf: { column: 'cpf', schema: optional(cpf), castAsText: true },
      departamento: { column: 'departamento', schema: optional({ type: 'string', maxLength: 5 }) },
      formacao: {
        column: 'formacao',
        schema: optional({
          type: 'string',
          enum: ['Graduação', 'Especialização', 'Mestrado', 'Doutorado', null],
        }),
      },
      dataAdmissao: { column: 'data_admissao', schema: optional(date), castAsText: true },
      tipoJornadaTrabalho: {
        column: 'tipo_jornada_trabalho',
        schema: optional({ type: 'string', enum: ['20h', '40h', 'DE', null] }),
      },
      salario: { column: 'salario', schema: optional({ type: 'number' }) },
    },
  },
  {
    path: '/turmas',
    table: 'turma',
    keys: ['idTurma'],
    required: ['codDisc'],
    fields: {
      idTurma: { column: 'id_turma', schema: int32, paramSchema: int32Param, generated: true },
      codDisc: { column: 'cod_disc', schema: { type: 'string', maxLength: 8 } },
      numero: { column: 'numero', schema: optional(int32) },
      ano: { column: 'ano', schema: optional(int16) },
      semestre: { column: 'semestre', schema: optional(int16) },
    },
  },
  {
    path: '/leciona',
    table: 'leciona',
    keys: ['idTurma', 'matProfessor'],
    required: ['idTurma', 'matProfessor'],
    fields: {
      idTurma: { column: 'id_turma', schema: int32, paramSchema: int32Param },
      matProfessor: { column: 'mat_professor', schema: registration },
    },
  },
]
