import { afterEach, describe, expect, it, vi } from "vitest"
import {
  decisionFor,
  fullValueMarkdown,
  parsePermissionPrompt,
  promptMarkdown,
  readPromptFacts,
  takePromptFacts,
  trackPermissionPrompts,
  wrapPermissionCustom,
} from "./permission_custom_shim.js"

const HINT = ["", "↑↓ select · enter confirm"]
const ROWS5 = [
  "\x1b[1mPermission Required\x1b[0m",
  "bash: git push origin main",
  "",
  "▶ (y) Yes",
  "  (s) Yes, allow \"git push *\" for this session",
  "  (b) Yes, allow reads and writes to /repo",
  "  (n) No",
  "  (r) No, provide reason",
  ...HINT,
]
const ROWS4 = ROWS5.filter((_, i) => i !== 5)
/** 52.1.0+: the edit and save rows follow the decisions. */
const ROWS7 = [...ROWS5.slice(0, -HINT.length), "  (e) Edit pattern", "  (p) Save as a rule…", ...HINT]

/** A minimal pi.events: handlers by channel, and an emit. */
function bus() {
  const handlers = new Map<string, Set<(d: unknown) => void>>()
  return {
    on(ch: string, h: (d: unknown) => void) {
      const set = handlers.get(ch) ?? new Set()
      handlers.set(ch, set)
      set.add(h)
      return () => void set.delete(h)
    },
    emit(ch: string, d: unknown) {
      for (const h of handlers.get(ch) ?? []) h(d)
    },
  }
}
const uiPrompt = (requestId: string, value: string, forwarded = false) => ({
  requestId,
  source: "tool_call",
  surface: "bash",
  value,
  agentName: null,
  request: { surface: "bash", value, requester: { agentName: null, forwarded, sessionId: null } },
  forwarding: forwarded ? { requesterAgentName: "child", requesterSessionId: "c1" } : null,
})

/** A fake pi-permission-system call: mounts the factory like pi does and
 *  resolves with whatever reaches done(). `local` lets a test answer locally. */
function harness(lines: string[]) {
  let localDone: ((v: unknown) => void) | undefined
  const ui = {
    custom: vi.fn((factory: any) =>
      new Promise((resolve) => {
        localDone = resolve
        factory({}, {}, {}, (v: unknown) => resolve(v))
      })),
  }
  const opened: Array<{ input: any; resolve: (v: unknown) => void; id: string }> = []
  const dismissed: string[] = []
  const bridge = {
    openStock: vi.fn((input: any) => {
      let resolve!: (v: unknown) => void
      const promise = new Promise<unknown>((r) => (resolve = r))
      const id = `s${opened.length}`
      opened.push({ input, resolve, id })
      return { promise, id }
    }),
    dismissStock: vi.fn((id: string) => dismissed.push(id)),
  }
  wrapPermissionCustom(ui as any, bridge as any)
  const factory = (_t: unknown, _th: unknown, _k: unknown, _d: unknown) => ({ render: () => lines })
  return {
    call: (title = "Permission Required", kind = "permission") =>
      (ui.custom as any)(factory, { overlay: false, blocked: { kind, message: title } }) as Promise<unknown>,
    opened,
    dismissed,
    local: (v: unknown) => localDone?.(v),
  }
}
const tick = () => new Promise((r) => setTimeout(r, 0))

describe("parsePermissionPrompt", () => {
  it("maps 5 and 4 rows by position and keeps the prompt text", () => {
    const p5 = parsePermissionPrompt(ROWS5, "Permission Required")!
    expect(p5.rows.map((r) => r.action)).toEqual(["approve", "approveSession", "approveSessionBoth", "deny", "denyWithReason"])
    expect(p5.text).toBe("Permission Required\nbash: git push origin main")
    expect(parsePermissionPrompt(ROWS4, "x")!.rows.map((r) => r.action)).toEqual(["approve", "approveSession", "deny", "denyWithReason"])
  })
  it("refuses fewer than 4 rows", () => {
    expect(parsePermissionPrompt([...ROWS5.slice(0, 5), ...HINT], "x")).toBeUndefined()
  })
  it("ignores row-shaped lines in the command and joins wrapped labels", () => {
    const lines = [
      "Permission Required",
      "bash: cat <<EOF",
      "  (s) spoofed",
      "",
      "  (n) also spoofed",
      "EOF",
      "",
      "▶ (y) Yes",
      "  (s) Yes, allow reads and writes to \"/a/very/long/",
      "      path/*\" for this session",
      "  (n) No",
      "  (r) No, provide reason",
      ...HINT,
    ]
    const p = parsePermissionPrompt(lines, "Permission Required")!
    expect(p.rows.map((r) => r.action)).toEqual(["approve", "approveSession", "deny", "denyWithReason"])
    expect(p.rows[1]!.label).toBe('Yes, allow reads and writes to "/a/very/long/ path/*" for this session')
    expect(p.text).toContain("(s) spoofed")
  })
  it("refuses rows whose fixed labels don't match", () => {
    const renamed = ROWS4.map((l) => l.replace("(n) No", "(n) Nope"))
    expect(parsePermissionPrompt(renamed, "x")).toBeUndefined()
  })
  it("drops the local-only edit and save rows, keyed or keyless", () => {
    const actions = ["approve", "approveSession", "approveSessionBoth", "deny", "denyWithReason"]
    expect(parsePermissionPrompt(ROWS7, "x")!.rows.map((r) => r.action)).toEqual(actions)
    // A remap that took e/p leaves those rows without a key; the highlight can sit on one.
    const keyless = ROWS7.map((l) => l.replace("(e) ", "").replace("  (p) ", "▶ ").replace("▶ (y)", "  (y)"))
    const p = parsePermissionPrompt(keyless, "x")!
    expect(p.rows.map((r) => r.action)).toEqual(actions)
    expect(p.rows.at(-1)!.label).toBe("No, provide reason")
  })
  it("refuses a decision row after the local-only rows, and a deny-only prompt", () => {
    const after = [...ROWS7.slice(0, -HINT.length), "  (z) Yes", ...HINT]
    expect(parsePermissionPrompt(after, "x")).toBeUndefined()
    // Re-shown after a failed deny save: only n, r and save. Left local.
    const denyOnly = ["Permission Required", "bash: x", "", "▶ (n) No", "  (r) No, provide reason", "  (p) Save as a rule…", ...HINT]
    expect(parsePermissionPrompt(denyOnly, "x")).toBeUndefined()
  })
})

describe("permissions:ui_prompt facts", () => {
  afterEach(() => void takePromptFacts("", Number.MAX_SAFE_INTEGER))
  it("reads only well-typed fields", () => {
    expect(readPromptFacts(null)).toBeUndefined()
    expect(readPromptFacts({ value: "x" })).toBeUndefined()
    expect(readPromptFacts({ requestId: "r", request: { value: 3 } }, 1)).toEqual({ requestId: "r", at: 1 })
    expect(readPromptFacts(uiPrompt("r", "git push", true), 1)).toEqual({ requestId: "r", value: "git push", forwarded: true, at: 1 })
    // requester.forwarded absent: the top-level forwarding context decides.
    expect(readPromptFacts({ requestId: "r", forwarding: { requesterAgentName: null } }, 1)!.forwarded).toBe(true)
  })
  it("is taken once, fresh, and only for the dialog showing its value", () => {
    const b = bus()
    const off = trackPermissionPrompts(b)
    b.emit("permissions:ui_prompt", uiPrompt("r1", "git push origin main"))
    expect(takePromptFacts("bash: git push origin main")!.requestId).toBe("r1")
    expect(takePromptFacts("bash: git push origin main")).toBeUndefined()
    b.emit("permissions:ui_prompt", uiPrompt("r2", "rm -rf build"))
    expect(takePromptFacts("bash: git push origin main")).toBeUndefined()
    b.emit("permissions:ui_prompt", uiPrompt("r3", "git push origin main"))
    expect(takePromptFacts("bash: git push origin main", Date.now() + 5000)).toBeUndefined()
    off()
  })
  it("forgets a prompt once its decision arrives, and stops on unsubscribe", () => {
    const b = bus()
    const off = trackPermissionPrompts(b)
    b.emit("permissions:ui_prompt", uiPrompt("r1", "ls"))
    b.emit("permissions:decision", { requestId: "other" })
    b.emit("permissions:decision", { requestId: "r1" })
    expect(takePromptFacts("bash: ls")).toBeUndefined()
    off()
    b.emit("permissions:ui_prompt", uiPrompt("r2", "ls"))
    expect(takePromptFacts("bash: ls")).toBeUndefined()
  })
  it("fences the full value only when the dialog shortened it", () => {
    expect(fullValueMarkdown("ls", "bash: ls")).toBeUndefined()
    expect(fullValueMarkdown("echo ``` x", "bash: echo …")).toBe(
      ["**Full value** (shortened in the dialog):", "", "````", "echo ``` x", "````"].join("\n"),
    )
  })
})

describe("decisionFor", () => {
  it("builds the dialog's decisions", () => {
    expect(decisionFor("approveSessionBoth", { wholeSession: true })).toEqual({ approved: true, state: "approved_for_serving_session", sessionGrantWidth: "family" })
    expect(decisionFor("denyWithReason", { reason: " too\nrisky " })).toEqual({ approved: false, state: "denied_with_reason", denialReason: "too risky" })
    expect(decisionFor("denyWithReason", { reason: "" })).toEqual({ approved: false, state: "denied" })
  })
})

describe("wrapPermissionCustom", () => {
  it("a phone answer settles the dialog with the mapped decision", async () => {
    const h = harness(ROWS5)
    const result = h.call()
    await tick()
    expect(h.opened[0]!.input.options[1]).toBe('Yes, allow "git push *" for this session')
    h.opened[0]!.resolve('Yes, allow "git push *" for this session')
    expect(await result).toEqual({ approved: true, state: "approved_for_session" })
  })
  it("a local answer dismisses the phone card", async () => {
    const h = harness(ROWS4)
    const result = h.call()
    await tick()
    h.local({ approved: false, state: "denied" })
    expect(await result).toEqual({ approved: false, state: "denied" })
    await tick()
    expect(h.dismissed).toEqual(["s0"])
  })
  it("a forwarded ask asks for the scope", async () => {
    const h = harness(ROWS4)
    const result = h.call("Permission Required (Subagent)")
    await tick()
    h.opened[0]!.resolve(h.opened[0]!.input.options[1])
    await tick()
    h.opened[1]!.resolve("The whole session")
    expect(await result).toEqual({ approved: true, state: "approved_for_serving_session" })
  })
  it("deny with reason collects the reason", async () => {
    const h = harness(ROWS4)
    const result = h.call()
    await tick()
    h.opened[0]!.resolve("No, provide reason")
    await tick()
    h.opened[1]!.resolve("not now")
    expect(await result).toEqual({ approved: false, state: "denied_with_reason", denialReason: "not now" })
  })
  it("passes through other custom calls and unparseable dialogs", async () => {
    const other = harness(ROWS5)
    void other.call("Settings", "settings")
    const bad = harness(ROWS5.slice(0, 4))
    void bad.call()
    await tick()
    expect(other.opened).toHaveLength(0)
    expect(bad.opened).toHaveLength(0)
  })

  it("mirrors a 52.1.0+ dialog without its edit and save rows", async () => {
    const h = harness(ROWS7)
    const result = h.call()
    await tick()
    expect(h.opened[0]!.input.options).toEqual([
      "Yes",
      'Yes, allow "git push *" for this session',
      "Yes, allow reads and writes to /repo",
      "No",
      "No, provide reason",
    ])
    h.opened[0]!.resolve("No")
    expect(await result).toEqual({ approved: false, state: "denied" })
  })
  it("takes forwarded and the full value from permissions:ui_prompt", async () => {
    const b = bus()
    const off = trackPermissionPrompts(b)
    const long = "git push origin main --force-with-lease=main:abc123 --no-verify"
    const lines = ROWS4.map((l) => l.replace("bash: git push origin main", "bash: git push origin main --force-with…"))
    const h = harness(lines)
    // Untitled as a subagent ask: only the event says it was forwarded.
    b.emit("permissions:ui_prompt", uiPrompt("r1", long, true))
    const result = h.call()
    await tick()
    expect(h.opened[0]!.input.markdown).toContain(["```", long, "```"].join("\n"))
    h.opened[0]!.resolve(h.opened[0]!.input.options[1])
    await tick()
    expect(h.opened[1]!.input.title).toBe("Grant it for")
    h.opened[1]!.resolve("The whole session")
    expect(await result).toEqual({ approved: true, state: "approved_for_serving_session" })
    off()
  })

  it("sends markdown and follow-ups, and settles from one response", async () => {
    const h = harness(ROWS4)
    const result = h.call()
    await tick()
    const req = h.opened[0]!.input
    expect(req.markdown).toContain("**Permission Required**")
    expect(req.followups).toEqual([null, null, null, { method: "input", title: "Reason for denying" }])
    h.opened[0]!.resolve({ value: "No, provide reason", followup: "not now" })
    expect(await result).toEqual({ approved: false, state: "denied_with_reason", denialReason: "not now" })
    expect(h.opened).toHaveLength(1)
  })
})

describe("promptMarkdown", () => {
  it("formats facts, prose and multi-line values", () => {
    const md = promptMarkdown([
      "Permission Required",
      "tool    : bash",
      "command : cat <<EOF",
      "          hello",
      "          EOF",
      "why     : touches files outside the repo",
    ].join("\n"))
    expect(md).toBe([
      "**Permission Required**",
      "",
      "- **tool:** `bash`",
      "- **command:**",
      "",
      "  ```",
      "  cat <<EOF",
      "  hello",
      "  EOF",
      "  ```",
      "",
      "- **why:** touches files outside the repo",
    ].join("\n"))
  })
})
