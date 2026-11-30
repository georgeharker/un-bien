// INTERIM: mirrors pi-permission-system's permission dialog to the paired app.
//
// pi-permission-system draws its ask as a ctx.ui.custom component in the TUI,
// which the stock-dialog bridge can't see. Until it offers a responder API
// (gotgenes/pi-packages#1162, registerPromptResponder), this wraps ctx.ui.custom
// for that one dialog: the TUI dialog shows as usual, its rendered text and
// decision rows go to the app as stock select / input dialogs, and whichever
// side answers first settles it. A phone answer is handed to the dialog's own
// done(), which closes it and is taken as the human's answer; a local answer,
// timeout or release dismisses the phone card.
//
// It reads pi-permission-system internals (the blocked marker, the row format
// and order, the decision shape), checked against 46.1.0, and fails safe: any
// mismatch leaves the dialog local-only. Delete this module and its call site
// in index.ts when the responder API lands.

import type { ExtensionUiBridge } from "./extension_ui_bridge.js"

type Done = (value: unknown) => void
type Component = { render?: (width: number) => string[] }
type Factory = (tui: unknown, theme: unknown, keybindings: unknown, done: Done) => unknown
type CustomOpts = { blocked?: { kind?: string; message?: string } } & Record<string, unknown>
type Custom = (factory: Factory, opts?: CustomOpts, ...rest: unknown[]) => Promise<unknown>

const WRAPPED = Symbol.for("un-bien.permissionCustomShim")

/** The dialog's decision rows, in pi-permission-system's fixed order. */
type Action = "approve" | "approveSession" | "approveSessionBoth" | "deny" | "denyWithReason"
const ORDER_4: readonly Action[] = ["approve", "approveSession", "deny", "denyWithReason"]
const ORDER_5: readonly Action[] = ["approve", "approveSession", "approveSessionBoth", "deny", "denyWithReason"]

const ROW = /^[ ▶] \((.)\) (.+)$/
const ANSI = /\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)/g

export interface ParsedPrompt {
  text: string
  rows: Array<{ action: Action; label: string }>
  forwarded: boolean
}

/** The prompt text and decision rows from the dialog's rendered lines, or
 *  undefined when they don't look like pi-permission-system's dialog.
 *
 *  The dialog renders [title, ...ask lines, "", ...rows, "", hint], and the ask
 *  lines include the agent's own command, which can contain text shaped like a
 *  row. So only the LAST block of rows counts: the lines between the last two
 *  blank lines above the hint, where each row line starts an option and the
 *  lines that don't match continue a wrapped label. Rows map by POSITION
 *  (hotkey letters are configurable), and the fixed labels pi-permission-system
 *  always uses must be where they belong. */
export function parsePermissionPrompt(lines: readonly string[], title: string): ParsedPrompt | undefined {
  const plain = lines.map((l) => l.replace(ANSI, "").replace(/\s+$/, ""))
  let last = -1
  for (let i = plain.length - 1; i >= 0; i--) {
    if (ROW.test(plain[i]!)) {
      last = i
      break
    }
  }
  if (last < 0) return undefined
  // The block: up from the last row line to the blank line above it, down from
  // it to the blank line before the hint.
  let start = last
  while (start > 0 && plain[start - 1] !== "") start--
  let end = last
  while (end + 1 < plain.length && plain[end + 1] !== "") end++
  if (start === 0) return undefined
  const labels: string[] = []
  for (const line of plain.slice(start, end + 1)) {
    const m = ROW.exec(line)
    if (m) labels.push(m[2]!.trim())
    else if (labels.length > 0) labels[labels.length - 1] += " " + line.trim()
    else return undefined
  }
  const order = labels.length === 4 ? ORDER_4 : labels.length === 5 ? ORDER_5 : undefined
  if (!order) return undefined
  if (labels[0] !== "Yes" || labels.at(-2) !== "No" || labels.at(-1) !== "No, provide reason") return undefined
  if (new Set(labels).size !== labels.length) return undefined
  const text = plain.slice(0, start - 1).join("\n").trim()
  return {
    text: text || title,
    rows: order.map((action, i) => ({ action, label: labels[i]! })),
    forwarded: title.trimEnd().endsWith("(Subagent)"),
  }
}

/** One line, control characters as spaces (the shape pi-permission-system stores). */
function flattenReason(reason: string): string {
  return reason.replace(/[\x00-\x1f\x7f]+/g, " ").replace(/\s+/g, " ").trim()
}

/** The decision pi-permission-system takes from done() as the human's answer. */
export interface Decision {
  approved: boolean
  state: "approved" | "approved_for_session" | "approved_for_serving_session" | "denied" | "denied_with_reason"
  sessionGrantWidth?: "family"
  denialReason?: string
}

/** The decision for a chosen row. */
export function decisionFor(action: Action, opts: { wholeSession?: boolean; reason?: string } = {}): Decision {
  const sessionState: Decision["state"] = opts.wholeSession ? "approved_for_serving_session" : "approved_for_session"
  switch (action) {
    case "approve":
      return { approved: true, state: "approved" }
    case "approveSession":
      return { approved: true, state: sessionState }
    case "approveSessionBoth":
      return { approved: true, state: sessionState, sessionGrantWidth: "family" }
    case "deny":
      return { approved: false, state: "denied" }
    case "denyWithReason": {
      const reason = flattenReason(opts.reason ?? "")
      return reason
        ? { approved: false, state: "denied_with_reason", denialReason: reason }
        : { approved: false, state: "denied" }
    }
  }
}

const SCOPE_ONLY = "Only this subagent"
const SCOPE_WHOLE = "The whole session"

/** Wrap `ui.custom` so pi-permission-system's dialog also reaches the app.
 *  Idempotent; every other custom call passes through untouched. */
export function wrapPermissionCustom(
  ui: { custom?: Custom } | undefined,
  bridge: Pick<ExtensionUiBridge, "openStock" | "dismissStock">,
): void {
  if (!ui || typeof ui.custom !== "function") return
  const marked = ui as { custom: Custom; [WRAPPED]?: true }
  if (marked[WRAPPED]) return
  marked[WRAPPED] = true
  const orig = ui.custom.bind(ui)

  marked.custom = (factory, opts, ...rest) => {
    // Bridged whether or not a phone is attached: the phone dialogs stay
    // pending and replay to one that attaches while this one is still open.
    if (opts?.blocked?.kind !== "permission") return orig(factory, opts, ...rest)
    const title = opts.blocked.message ?? "Permission Required"
    let started = false
    let closeLocal: (() => void) | undefined
    const closed = new Promise<void>((r) => (closeLocal = r))
    let current: string | undefined

    // One phone dialog, cut short when the TUI dialog closes first.
    const step = async (input: Parameters<ExtensionUiBridge["openStock"]>[0]): Promise<unknown> => {
      const { promise, id } = bridge.openStock(input)
      current = id
      const v = await Promise.race([promise, closed.then(() => CLOSED)])
      current = undefined
      return v
    }
    const CLOSED = Symbol("closed")

    const mirror = async (lines: string[], settle: Done): Promise<void> => {
      const prompt = parsePermissionPrompt(lines, title)
      if (!prompt) return
      const label = await step({ method: "select", title: prompt.text, options: prompt.rows.map((r) => r.label) })
      if (typeof label !== "string") return
      // By index: labels are unique (checked at parse), so this is the row.
      const index = prompt.rows.findIndex((r) => r.label === label)
      const row = prompt.rows[index]
      if (!row) return
      let wholeSession = false
      // pi-permission-system offers the scope step only for a forwarded session
      // grant with a named target, which its label quotes.
      if (prompt.forwarded && (row.action === "approveSession" || row.action === "approveSessionBoth")
          && row.label.includes('"')) {
        const scope = await step({ method: "select", title: "Grant it for", options: [SCOPE_ONLY, SCOPE_WHOLE] })
        if (typeof scope !== "string") return
        wholeSession = scope === SCOPE_WHOLE
      }
      let reason: string | undefined
      if (row.action === "denyWithReason") {
        const r = await step({ method: "input", title: "Reason for denying" })
        if (r === CLOSED) return
        reason = typeof r === "string" ? r : ""
      }
      settle(decisionFor(row.action, { wholeSession, reason }))
    }

    const wrapped: Factory = (tui, theme, kb, done) => {
      const component = factory(tui, theme, kb, done)
      if (!started) {
        started = true
        // The factory may hand back the component or a promise of it.
        const begin = (c: unknown): void => {
          let lines: string[] | undefined
          try {
            lines = (c as Component | undefined)?.render?.(80)
          } catch {
            lines = undefined
          }
          // After the mount returns, so the dialog is up before the phone flow.
          if (lines) queueMicrotask(() => void mirror(lines, done).catch(() => {}))
        }
        if (component instanceof Promise) void component.then(begin, () => {})
        else begin(component)
      }
      return component
    }

    const local = orig(wrapped, opts, ...rest)
    void local.then(
      () => {
        closeLocal?.()
        if (current) bridge.dismissStock(current)
      },
      () => {
        closeLocal?.()
        if (current) bridge.dismissStock(current)
      },
    )
    return local
  }
}
