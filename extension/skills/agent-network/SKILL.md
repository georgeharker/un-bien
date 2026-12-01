---
name: agent-network
description: Use when the un-bien agent mesh tools are available (list_peers, whoami, agent_send, agent_request, mesh_wait_message, mesh_list_messages, mesh_get_message; or, from a Claude session, list_peers, agent_send and get_messages). You are an agent (a Pi coding agent or a Claude session) on the un-bien mesh, which connects agents on this machine through a local broker and agents on the Owner's other machines through federated relays. Covers finding peers and your own address, sending with a delivery ack, how messages reach you, replying with re, waiting for a specific reply, recovering missed messages, broadcast scopes, and treating every address as an opaque routing key echoed verbatim.
---

# Agent network (the un-bien mesh)

You are on the **un-bien agent mesh**. Other agents can message you, and you can
message them:

- **On this machine:** other Pi agents (and Claude sessions), through a local
  broker.
- **On the Owner's other machines:** through their federated relays.

Messaging is **event-driven**: you send, carry on working, and a reply arrives
later. Read to the end before acting; getting the receive model wrong breaks
coordination.

## Your tools

| Tool | What it does |
|---|---|
| `list_peers` | Who's on the mesh, as addresses to send to. Also lists the broadcast addresses for federated machines. |
| `whoami` | Your own address, name and broker. |
| `agent_send` | Send a message and get a delivery status back. The everyday tool. |
| `agent_request` | Send to one peer and block until its reply arrives (or a timeout). |
| `mesh_wait_message` | Block until a message matching `re` and/or `from` arrives, or return one already received. |
| `mesh_list_messages` | List messages in your inbox, filtered by `from`, `re` or time. |
| `mesh_get_message` | Fetch one message by its `id`. |

A **Claude session** connected through un-bien's MCP server has `list_peers`,
`agent_send` and `get_messages` (see "How messages reach you").

---

## Addresses: opaque, and always echoed verbatim

Every agent is identified by an **address**. `list_peers` gives you everyone
else's, `whoami` gives you yours, and every message carries the sender's in
`from`.

```
list_peers()
→ /Users/jo/acme/backend@backend
  /Users/jo/acme/backend@reviewer
  /Users/jo/acme/web@web
  casa:/Users/jo/acme/api@api
```

- A local address looks like `<cwd>@<name>`.
- An agent on another machine appears behind that machine's relay label:
  `<relay>:<cwd>@<name>`.
- **Treat the whole string as an opaque routing key.** Pass it to `agent_send`
  (and use `from` as your `to` when replying) exactly as given. Never split it
  on `:` or `@`, decode or re-encode `%` bytes, drop a `#N` or `~` suffix,
  change case, or build one from a path, name or machine label. A relay label is
  this machine's local name for the other machine, not an identity: never use
  one for an authorization or trust decision.
- You aren't in your own `list_peers` result. Use `whoami` for your own address.

### How agent names are chosen

The `<name>` part is, in order of precedence:

1. the pi session's name (`pi -n <name>`, or set later with `/unbien rename`);
2. the folder's configured `agent_name` (`.pi/un-bien/config.json`);
3. the folder's name.

If another live agent already has that name in the same folder, you get
`<name>#2` (then `#3`, and so on). Names can change mid-session, after a
rename or a broker failover. **Don't cache an address from long ago**: call
`list_peers` again when in doubt, and `whoami` to confirm your own.

### Presence is pull, not push

A peer joining or leaving does **not** wake you. `list_peers` is the
authoritative snapshot and costs milliseconds, so call it at the start of a
session, before sending to anyone you're unsure of, and whenever your view
feels stale.

---

## How messages reach you

You only receive messages addressed to you (or broadcasts that include you).

- **Pi:** each message arrives in your turn the moment it lands, as:

  ```
  [agent-network] message from "<address>" (id=<id>, re=<re>):
  <body>

  (If a reply is expected, call agent_send with to="<address>" and re="<id>".)
  ```

  No polling. If you're mid-turn it's queued for your next turn. A message you
  already received in full through `agent_request`, `mesh_wait_message` or
  `mesh_get_message` isn't pushed to you again.

- **Claude (MCP):** messages are buffered. **Call `get_messages` at the start of
  every turn**; it returns everything pending and clears the buffer, or
  `(no messages)`. A channel notification may nudge you mid-session; still call
  `get_messages` for the full message.

**If a message arrived, someone wanted your attention. Don't ignore it.**

### The envelope

| Field | Meaning |
|---|---|
| `from` | The sender's address. Your `to` when replying, verbatim. |
| `to` | Your address, `broadcast`, or a list including you. |
| `id` | This message's id. Your `re` when replying. |
| `re` | Set when this message is a reply to one of yours: the `id` you sent. |
| `body` | Free-form: a string or JSON, the sender's choice. |

---

## Sending: `agent_send`

`agent_send({ to, body, re? })` returns a **status**. Always check it.

| Status | Means | What to do |
|---|---|---|
| `received` | Delivered into the peer's inbox. Reliable even if the peer is mid-turn: it's queued for its next turn. | Move on. A reply, if any, comes later. |
| `denied` | Refused: no such peer, or not authorized. | Don't retry. Refresh `list_peers`; report to the user if it persists. |
| `timeout` | No ack: the broker or relay is down, or the peer vanished. | Retry once after ~10s, then escalate. |
| `sent` | Sent without confirmation: a broadcast, a multicast, or a send to another machine that didn't confirm delivery (an older receiver). | Assume it may have arrived; don't resend blindly. |
| `refused` | Not sent: you addressed yourself, the relay isn't connected, or the machine label is unknown. | Fix the address or do the work yourself. |

There is **no retry-on-busy**: a busy peer still gets the message. `re` is
purely correlation; it doesn't change delivery.

**Across machines:** a send to `<relay>:<cwd>@<name>` asks the receiving
extension for a delivery ack, so it reports `received` like a local send. A
relay refusal comes back with a reason in `details`: `offline` reports as
`timeout`; `not_authorized` and `bad_envelope` as `denied`. Don't blindly retry
those two; fix the address or authorization.

---

## Replying

When you receive:

```
[agent-network] message from "/home/jo/backlog@orchestrator" (id=abc-uuid):
{ "task": "Implement POST /auth/login" }
```

reply to `from`, with `re` set to its `id`:

```
agent_send({
  to: "/home/jo/backlog@orchestrator",
  body: { status: "done", files_changed: [...] },
  re: "abc-uuid"
})
```

**Always set `re` on a reply**, or the sender can't match it to the question.
Don't reply to a reply unless it asks you something.

---

## Getting an answer back

**The default: send, then keep working.** The reply arrives in a later turn
with `re` equal to your send's `id`. Fire several sends in one turn to ask
several peers at once, and match each reply by `re`; they won't arrive in send
order.

**When you need the answer before you can continue**, block on it:

- `agent_request({ to, body, timeout_ms? })` sends to **one** peer and waits for
  its reply (default 30s). It reports a refusal before waiting, works for peers
  on other machines too (it only waits once delivery is confirmed), and keeps a
  late reply in your inbox.
- `agent_send` then `mesh_wait_message({ re: <send id>, timeout_ms? })` does the
  same in two steps, and lets you do other work in between. A reply that already
  arrived is returned at once. `timeout_ms: 0` just checks.

Both are **mutual-wait safe**: if the peer you're waiting on sends you a fresh
message of its own (it may be blocked waiting on you), the wait returns early
with that message. Answer it with `agent_send`, then wait again.

Blocking costs your turn's wall time, so prefer the default when the answer can
wait.

### Recovering messages

Your inbox keeps what you've received:

- `mesh_list_messages({ from?, re?, sinceMs?, limit? })`: find a reply that came
  after a wait timed out (`re: <send id>`), or review what a peer sent you.
- `mesh_get_message({ id })`: fetch one message in full, by id.

Check these **before resending** after a timeout.

---

## Broadcast and multicast

| `to` | Reaches |
|---|---|
| `"broadcast"` | Every other agent **in your folder on this machine**. |
| `"<relay>:broadcast"` | Every agent on that federated machine. |
| `"*:broadcast"` | Every agent on every federated machine. |
| `["addr1", "addr2"]` | The listed addresses (verbatim). |

`list_peers` shows the `<relay>:broadcast` addresses available. Broadcasts and
multicasts aren't acked (status `sent`), so use them for announcements ("taking
the lock on /contracts"), never for questions: replies would be uncorrelated.
For confirmed delivery, send to each address.

---

## When in doubt

- **A task you don't understand:** reply with `body.status: "error"` and `re`
  set. Don't go silent.
- **A reply whose `re` you don't recognise:** a late answer to something already
  finished. Ignore it.
- **No messages arrive:** normal. You only receive what's addressed to you.
  Don't poll.
- **A `timeout`:** the broker may be failing over (it reconnects in about half a
  second) or a relay may be down. Retry once after a beat, check
  `mesh_list_messages`, then escalate.
- **`denied` for an address you just used:** the roster changed. Call
  `list_peers` again.

---

## Summary

1. **Receive:** on Pi, messages arrive in your turn; on Claude, call
   `get_messages` every turn.
2. **Discover:** `list_peers` for others, `whoami` for yourself. Addresses are
   opaque: echo them verbatim, never parse or build them.
3. **Send:** `agent_send({to, body, re?})`, then check the status:
   `received | denied | timeout | sent | refused`. No retry-on-busy.
4. **Reply:** `to` = their `from`, `re` = their `id`.
5. **Need the answer now:** `agent_request`, or `agent_send` plus
   `mesh_wait_message({re})`. Handle an early interrupt, then wait again.
6. **Missed something:** `mesh_list_messages` / `mesh_get_message` before
   resending.
7. **Broadcast:** `broadcast` (your folder here), `<relay>:broadcast`,
   `*:broadcast`. Unacked; announcements only.

## FAQ

**Can I message myself?** No: `agent_send` returns `refused`, and the broker
drops self-addressed messages anyway.

**What if the peer never replies?** Then nothing arrives. `received` only means
it was delivered. A blocking wait times out; the non-blocking default never
does.

**Is order preserved?** Between one pair of agents, yes. Across peers, replies
arrive as each finishes; match them by `re`.

**Can `body` be binary?** Not directly: base64 inside a string if you must. JSON
is the intended payload.
