export const cpfPattern = '^-?[0-9]{1,13}$'
const storedCpfPattern = '^(0|-?[1-9][0-9]{0,12})$'

type Kind = 'text' | 'cpf' | 'int' | 'number' | 'date' | 'contacts'

export type Field = {
  kind: Kind
  maxLength?: number
  values?: string[]
  min?: number
  max?: number
  exclusiveMin?: number
}

type DeleteAction = 'setNull' | 'cascade' | 'restrict'

export type Reference = {
  fields: string[]
  target: string
  targetFields: string[]
  onDelete: DeleteAction
}

export type Model = {
  fields: Record<string, Field>
  key: string[]
  required?: string[]
  unique?: string[][]
  references?: Reference[]
  sequence?: string
}

const text: Field = { kind: 'text' }
const cpf: Field = { kind: 'cpf' }
const date: Field = { kind: 'date' }
const integer: Field = { kind: 'int', min: -2_147_483_648, max: 2_147_483_647 }
const smallInt: Field = { kind: 'int', min: -32_768, max: 32_767 }
const number: Field = { kind: 'number' }
const contacts: Field = { kind: 'contacts' }

function varchar(maxLength: number): Field {
  return { ...text, maxLength }
}

function enumField(...values: string[]): Field {
  return { ...text, values }
}

function reference(field: string, target: string, targetField: string, onDelete: DeleteAction): Reference {
  return { fields: [field], target, targetFields: [targetField], onDelete }
}

const registration = varchar(7)
const departmentCode = varchar(5)
const subjectCode = varchar(8)

export const models: Record<string, Model> = {
  usuario: {
    key: ['cpf'],
    required: ['nome'],
    unique: [['login']],
    fields: {
      cpf, nome: varchar(100), dataNascimento: date, email: contacts,
      telefone: contacts, login: varchar(45), senha: varchar(32),
    },
  },
  professor: {
    key: ['matProfessor'],
    unique: [['cpf']],
    references: [
      reference('cpf', 'usuario', 'cpf', 'setNull'),
      reference('departamento', 'departamento', 'codDepto', 'setNull'),
    ],
    fields: {
      matProfessor: registration, cpf, departamento: departmentCode,
      formacao: enumField('Graduação', 'Especialização', 'Mestrado', 'Doutorado'),
      dataAdmissao: date, tipoJornadaTrabalho: enumField('20h', '40h', 'DE'), salario: number,
    },
  },
  departamento: {
    key: ['codDepto'],
    required: ['nome'],
    references: [reference('chefe', 'professor', 'matProfessor', 'setNull')],
    fields: {
      codDepto: departmentCode, nome: varchar(50), chefe: registration,
      orcamento: { ...number, exclusiveMin: 0 }, comissal: number,
    },
  },
  curso: {
    key: ['idCurso'],
    sequence: 'idCurso',
    required: ['nome', 'turno'],
    unique: [['nome', 'turno', 'campus', 'nivel']],
    fields: {
      idCurso: integer, nome: varchar(100), grau: enumField('Bacharelado', 'Licenciatura Plena'),
      turno: enumField('Matutino', 'Vespertino', 'Noturno', 'Turno Indefinido'),
      campus: varchar(100), nivel: enumField('Graduação', 'Mestrado', 'Doutorado', 'Lato'),
    },
  },
  estudante: {
    key: ['matEstudante'],
    unique: [['cpf']],
    references: [reference('cpf', 'usuario', 'cpf', 'setNull')],
    fields: {
      matEstudante: registration, cpf, mc: { ...integer, min: -99, max: 99 }, anoIngresso: integer,
    },
  },
  vinculo: {
    key: ['idVinculo'],
    sequence: 'idVinculo',
    references: [
      reference('matEstudante', 'estudante', 'matEstudante', 'setNull'),
      reference('curso', 'curso', 'idCurso', 'setNull'),
    ],
    fields: {
      idVinculo: integer, matEstudante: registration, curso: integer, dataEntrada: date,
      status: enumField('Ativo', 'Cancelada', 'Formando', 'Graduado'), dataSaida: date,
    },
  },
  projeto: {
    key: ['idProjeto'],
    fields: { idProjeto: integer, descricao: text },
  },
  plano: {
    key: ['matEstudante', 'ano'],
    references: [
      reference('idProjeto', 'projeto', 'idProjeto', 'cascade'),
      reference('matProfessor', 'professor', 'matProfessor', 'setNull'),
      // SET NULL in PostgreSQL fails here because matEstudante is part of the primary key.
      reference('matEstudante', 'estudante', 'matEstudante', 'restrict'),
    ],
    fields: { idProjeto: integer, matProfessor: registration, matEstudante: registration, ano: integer },
  },
  disciplina: {
    key: ['codDisc'],
    required: ['nome'],
    references: [
      reference('preReq', 'disciplina', 'codDisc', 'setNull'),
      reference('deptoResponsavel', 'departamento', 'codDepto', 'setNull'),
    ],
    fields: {
      codDisc: subjectCode, nome: varchar(40), preReq: subjectCode,
      creditos: { ...smallInt, min: 1, max: 11 }, deptoResponsavel: departmentCode,
    },
  },
  semestre: {
    key: ['ano', 'semestre'],
    fields: { ano: smallInt, semestre: smallInt, dataInicio: date, dataFim: date },
  },
  sala: {
    key: ['idSala'],
    sequence: 'idSala',
    fields: { idSala: integer, descricao: text },
  },
  horario: {
    key: ['idHorario'],
    sequence: 'idHorario',
    required: ['dia', 'slot'],
    fields: { idHorario: integer, dia: varchar(15), slot: smallInt },
  },
  turma: {
    key: ['idTurma'],
    sequence: 'idTurma',
    required: ['codDisc'],
    unique: [['codDisc', 'numero', 'semestre', 'ano']],
    references: [
      reference('codDisc', 'disciplina', 'codDisc', 'cascade'),
      { fields: ['ano', 'semestre'], target: 'semestre', targetFields: ['ano', 'semestre'], onDelete: 'restrict' },
    ],
    fields: { idTurma: integer, codDisc: subjectCode, numero: integer, ano: smallInt, semestre: smallInt },
  },
  leciona: {
    key: ['idTurma', 'matProfessor'],
    references: [
      reference('idTurma', 'turma', 'idTurma', 'cascade'),
      reference('matProfessor', 'professor', 'matProfessor', 'cascade'),
    ],
    fields: { idTurma: integer, matProfessor: registration },
  },
  alocacao: {
    key: ['idTurma', 'idHorario'],
    unique: [['idHorario', 'idSala']],
    fields: { idTurma: integer, idHorario: integer, idSala: integer },
  },
  cursa: {
    key: ['matEstudante', 'idTurma'],
    references: [
      reference('idTurma', 'turma', 'idTurma', 'cascade'),
      reference('matEstudante', 'estudante', 'matEstudante', 'cascade'),
    ],
    fields: { matEstudante: registration, idTurma: integer, nota: number },
  },
}

export function requiredFields(model: Model) {
  return new Set([...model.key, ...(model.required ?? [])])
}

export function bsonType(field: Field) {
  switch (field.kind) {
    case 'cpf':
    case 'text': return 'string'
    case 'contacts': return 'array'
    default: return field.kind
  }
}

export function bsonFieldSchema(field: Field, required: boolean) {
  const type = bsonType(field)
  return {
    bsonType: required ? type : [type, 'null'],
    ...(field.maxLength !== undefined && { maxLength: field.maxLength }),
    ...(field.values && { enum: required ? field.values : [...field.values, null] }),
    ...(field.min !== undefined && { minimum: field.min }),
    ...(field.max !== undefined && { maximum: field.max }),
    ...(field.exclusiveMin !== undefined && { minimum: field.exclusiveMin, exclusiveMinimum: true }),
    ...(field.kind === 'cpf' && { pattern: storedCpfPattern }),
    ...(field.kind === 'contacts' && { items: { bsonType: ['string', 'null'] } }),
  }
}

export function toStoredValue(field: Field, value: unknown) {
  if (value == null) return null
  if (field.kind === 'cpf') return BigInt(value as string).toString()
  if (field.kind === 'date') return new Date(`${value}T00:00:00.000Z`)
  if (field.kind === 'int' && Object.is(value, -0)) return 0
  return value
}
