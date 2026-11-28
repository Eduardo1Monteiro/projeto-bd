import type { Pool } from 'pg'
import type { Resource } from './resources.js'

export type WriteFields = Record<string, unknown>
export type PrimaryKey = Record<string, string | number>

export function createRepository(pool: Pool, resource: Resource) {
  const table = `universidade.${resource.table}`
  const keyColumns = resource.keys.map((key) => resource.fields[key].column)
  const projection = Object.entries(resource.fields)
    .filter(([, field]) => field.read !== false)
    .map(([name, field]) => {
      const column = field.castAsText ? `${field.column}::text` : field.column
      return `${column} AS "${name}"`
    })
    .join(', ')

  // SQL identifiers come from the resource definitions. Request values use placeholders.
  function keyPredicate(offset: number) {
    return keyColumns.map((column, index) => `${column} = $${offset + index + 1}`).join(' AND ')
  }

  function keyValues(key: PrimaryKey) {
    return resource.keys.map((name) => key[name])
  }

  function writeEntries(data: WriteFields) {
    return Object.entries(resource.fields)
      .filter(([name, field]) => !field.generated && Object.hasOwn(data, name))
      .map(([name, field]) => ({ column: field.column, value: data[name] }))
  }

  async function list() {
    const { rows } = await pool.query(
      `SELECT ${projection} FROM ${table} ORDER BY ${keyColumns.join(', ')}`,
    )
    return rows
  }

  async function findByKey(key: PrimaryKey) {
    const { rows } = await pool.query(
      `SELECT ${projection} FROM ${table} WHERE ${keyPredicate(0)}`,
      keyValues(key),
    )
    return rows[0]
  }

  async function create(data: WriteFields) {
    const entries = writeEntries(data)
    const columns = entries.map(({ column }) => column).join(', ')
    const placeholders = entries.map((_, index) => `$${index + 1}`).join(', ')
    const { rows } = await pool.query(
      `INSERT INTO ${table} (${columns}) VALUES (${placeholders}) RETURNING ${projection}`,
      entries.map(({ value }) => value),
    )
    return rows[0]
  }

  async function update(key: PrimaryKey, data: WriteFields) {
    const entries = writeEntries(data)
    const assignments = entries.map(({ column }, index) => `${column} = $${index + 1}`).join(', ')
    const { rows } = await pool.query(
      `UPDATE ${table} SET ${assignments} WHERE ${keyPredicate(entries.length)} RETURNING ${projection}`,
      [...entries.map(({ value }) => value), ...keyValues(key)],
    )
    return rows[0]
  }

  async function remove(key: PrimaryKey) {
    const { rows } = await pool.query(
      `DELETE FROM ${table} WHERE ${keyPredicate(0)} RETURNING ${projection}`,
      keyValues(key),
    )
    return rows[0]
  }

  return { list, findByKey, create, update, remove }
}
