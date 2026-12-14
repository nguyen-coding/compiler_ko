// compiler-ko plugin: bridges the project's .kilo/ agents and commands into
// any host that loads this plugin (OpenCode via opencode.jsonc, Kilo CLI via
// .kilo/kilo.jsonc). .kilo/ stays the single source of truth - no copied
// agent/command files. Written in the JS subset of TS so it runs as-is.
// Shell blocks (!`...`) inside command templates are NOT expanded by this
// bridge; they pass through as literal text.

import { Plugin } from "@opencode/plugin"
import { readdir, readFile, stat } from "node:fs/promises"
import { join } from "node:path"

function parseFrontmatter(text) {
  const match = text.match(/^---\r?\n([\s\S]*?)\r?\n---\r?\n?/)
  if (!match) return { data: {}, body: text.trim() }
  const data = {}
  for (const line of match[1].split(/\r?\n/)) {
    const m = line.match(/^([A-Za-z0-9_-]+):\s*(.*)$/)
    if (!m) continue
    let value = m[2].trim()
    if (
      (value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'"))
    ) {
      value = value.slice(1, -1)
    }
    data[m[1]] = value
  }
  return { data, body: text.slice(match[0].length).trim() }
}

function tokenize(args) {
  const out = []
  const re = /"([^"]*)"|'([^']*)'|(\S+)/g
  let m
  while ((m = re.exec(args))) out.push(m[1] ?? m[2] ?? m[3])
  return out
}

function expand(template, argsRaw) {
  const raw = (argsRaw ?? "").trim()
  const tokens = tokenize(raw)
  let text = template
  if (/\$ARGUMENTS/.test(text)) text = text.replaceAll("$ARGUMENTS", raw)
  const placeholders = [...template.matchAll(/\$(\d+)/g)].map((m) => Number(m[1]))
  if (placeholders.length > 0) {
    const highest = Math.max(...placeholders)
    text = text.replace(/\$(\d+)/g, (_, n) => {
      const i = Number(n)
      return i === highest ? tokens.slice(i - 1).join(" ") : (tokens[i - 1] ?? "")
    })
  }
  if (!/\$ARGUMENTS|\$\d+/.test(template) && raw) text = text + "\n\n" + raw
  return text
}

async function findKiloDir(root) {
  for (const candidate of [join(root, ".kilo"), join(root, "..", ".kilo")]) {
    try {
      await stat(join(candidate, "agents"))
      return candidate
    } catch {}
  }
  return null
}

export default Plugin.define({
  id: "compiler-ko",
  async setup(ctx) {
    const kiloDir = await findKiloDir(ctx.location.directory)
    if (!kiloDir) {
      console.log("[compiler-ko] .kilo/agents not found, nothing to bridge")
      return
    }

    const agents = []
    const agentFiles = (await readdir(join(kiloDir, "agents")).catch(() => []))
      .filter((f) => f.endsWith(".md"))
      .sort()
    for (const file of agentFiles) {
      const text = await readFile(join(kiloDir, "agents", file), "utf8").catch(() => null)
      if (!text) continue
      const { data, body } = parseFrontmatter(text)
      agents.push({
        id: data.name || file.replace(/\.md$/, ""),
        description: data.description,
        mode: data.mode,
        system: body,
      })
    }
    if (agents.length > 0) {
      await ctx.agent.transform((editor) => {
        for (const agent of agents) {
          editor.update(agent.id, (target) => {
            if (agent.description) target.description = agent.description
            if (["primary", "subagent", "all"].includes(agent.mode)) target.mode = agent.mode
            if (agent.system) target.system = agent.system
          })
        }
      })
    }

    const existing = new Set()
    try {
      for (const command of await ctx.command.list()) existing.add(command.name)
    } catch {}

    const commands = []
    const commandDirs = (await readdir(join(kiloDir, "commands"), { withFileTypes: true }).catch(() => []))
      .filter((d) => d.isDirectory())
      .map((d) => d.name)
      .sort()
    for (const name of commandDirs) {
      if (existing.has(name)) continue
      const text = await readFile(join(kiloDir, "commands", name, name + ".md"), "utf8").catch(() => null)
      if (!text) continue
      const { data, body } = parseFrontmatter(text)
      commands.push({ name, description: data.description, template: body })
    }
    if (commands.length > 0) {
      await ctx.command.transform((editor) => {
        for (const command of commands) {
          editor.add({
            name: command.name,
            description: command.description,
            execute: async ({ sessionID, prompt, delivery }) => {
              await ctx.session.prompt({
                ...prompt,
                sessionID,
                text: expand(command.template, prompt?.text ?? ""),
                delivery,
              })
            },
          })
        }
      })
    }

    console.log(
      "[compiler-ko] bridged " + agents.length + " agents, " + commands.length + " commands from " + kiloDir,
    )
  },
})
