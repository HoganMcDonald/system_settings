// json-schema - a small chainable JSON Schema builder for OpenCode plugin tools.
//
// OpenCode V2 tools take JSON Schema input and no longer ship zod, so this
// mirrors the subset of zod calls our tool definitions use (string, number,
// boolean, enum, array, object, optional, describe, int, min, max). `build`
// returns plain JSON, and `optional` controls the parent object's `required`.

type Json = Record<string, unknown>

export class Field {
  constructor(
    readonly json: Json,
    readonly isOptional = false,
  ) {}

  protected with(extra: Json, isOptional = this.isOptional): this {
    const Ctor = this.constructor as new (json: Json, isOptional: boolean) => this
    return new Ctor({ ...this.json, ...extra }, isOptional)
  }

  optional(): this {
    return this.with({}, true)
  }

  describe(description: string): this {
    return this.with({ description })
  }

  build(): Json {
    return this.json
  }
}

export class NumberField extends Field {
  int(): this {
    return this.with({ type: "integer" })
  }
  min(minimum: number): this {
    return this.with({ minimum })
  }
  max(maximum: number): this {
    return this.with({ maximum })
  }
}

export class ArrayField extends Field {
  min(minItems: number): this {
    return this.with({ minItems })
  }
  max(maxItems: number): this {
    return this.with({ maxItems })
  }
}

export type Shape = Record<string, Field>

export function objectSchema(shape: Shape): Json {
  const properties = Object.fromEntries(Object.entries(shape).map(([key, field]) => [key, field.build()]))
  const required = Object.entries(shape)
    .filter(([, field]) => !field.isOptional)
    .map(([key]) => key)
  return { type: "object", properties, ...(required.length ? { required } : {}), additionalProperties: false }
}

export const s = {
  string: () => new Field({ type: "string" }),
  number: () => new NumberField({ type: "number" }),
  boolean: () => new Field({ type: "boolean" }),
  enum: (values: readonly string[]) => new Field({ type: "string", enum: [...values] }),
  array: (items: Field) => new ArrayField({ type: "array", items: items.build() }),
  object: (shape: Shape) => new Field(objectSchema(shape)),
}
