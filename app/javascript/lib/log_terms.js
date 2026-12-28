// Writes one condition of the WAF Logs search. TrafficQuery reads it, so what is
// special there gets a backslash here.
const escape = (value) => value.replace(/[\\\s()":*?[\]<>!&|-]/g, "\\$&")

const plainWord = /^[^\\\s()":*?[\]<>!&|-][^\\\s()":*?]*$/
const keyword = /^(and|or|not)$/i

const exact = (value) => {
  if (plainWord.test(value) && !keyword.test(value)) return value

  return `"${value.replace(/["\\]/g, "\\$&")}"`
}

const WRITE = {
  is: exact,
  contains: (value) => `*${escape(value)}*`,
  starts: (value) => `${escape(value)}*`,
  gte: (value) => `>=${value}`,
  lte: (value) => `<=${value}`,
  gt: (value) => `>${value}`,
  lt: (value) => `<${value}`,
}

const NEGATIVE = { is_not: "is", not_contains: "contains", not_starts: "starts" }

export function writeTerm({ field, condition, values }) {
  if (!field) return `${NEGATIVE[condition] ? "-" : ""}${exact(values[0])}`

  const base = NEGATIVE[condition] || condition
  const sign = NEGATIVE[condition] ? "-" : ""
  const written = values.map(WRITE[base])

  return `${sign}${field}:${written.length > 1 ? `(${written.join(" OR ")})` : written[0]}`
}

// A value typed with the signs of the syntax goes in as it is, or null.
export function writeTyped({ field, condition, text }) {
  const signed = /^([<>]=?\s*\d|\[.+\]$|\(.+\)$)|^\S*[*?]\S*$/.test(text)

  return signed ? `${condition === "is_not" ? "-" : ""}${field}:${text}` : null
}

// Whether somebody is typing the syntax: `status:>=400`, `-path:/x`, `a OR b`.
// `localhost:3000` is not: there is no such field.
export function looksTyped(text, fields) {
  const [, name] = text.match(/^[-!]?(\w+):\S/) || []

  return name ? fields.includes(name.toLowerCase()) : /^[-!(]\S|\s(and|or|not)\s|^".+"$/i.test(text)
}

// Beside other tags `a OR b` needs its own parentheses.
export const enclosed = (text) => (/\sor\s|\|\|/i.test(text) ? `(${text})` : text)
