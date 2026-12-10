// tool-content - helpers for OpenCode V2 tool results, whose `content` may be a
// plain string or a list of content parts.

export type TextPart = { type: "text"; text: string }
type Part = TextPart | { type: string; [key: string]: unknown }

export function appendText(content: string | readonly Part[] | undefined, text: string): Part[] {
  if (content === undefined || content === "") return [{ type: "text", text }]
  const parts: Part[] = typeof content === "string" ? [{ type: "text", text: content }] : [...content]
  return [...parts, { type: "text", text: `\n\n${text}` }]
}
