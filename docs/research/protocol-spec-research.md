# How to write "The SkyLight Protocol" as a specification

Research report, December 26, 2026. No repository was changed.

How to read it:

- Section 1 is the short version. Sections 2 to 10 answer the questions one by one. Section 11 lists mistakes I found in our own pages. Section 12 lists what the user has to decide.
- **Judgment** marks my own opinion. Claims about other specifications link to the page and section.
- Efforts are an agent's working time, roughly, with checks. The user's review comes on top.
- Counts of our own pages come from scripts I ran over the book's worktree and the Rust crates.

## 1. The short version

1. **Keep three voices apart in every entry**: what Big Sur does, what a compatible server or client has to do, and what our server does. Only the second uses MUST, SHOULD and MAY.
2. **BCP 14 binds our readers, never Apple.** A MUST needs proof that something breaks: a run that failed, or Apple's code refusing or relying on it. "In every sample" is not enough.
3. **Split "what we saw" from "what it means".** Today one tag covers both. 32 of the 38 table rows that say "unknown" are tagged `[mac]`, which looks like a known fact.
4. **Write the definition files in TOML, one file for each routine and each type.** No existing format has a place for evidence, samples and unknown fields. A test version works, and found a mistake in the `CreateWindow` page on its first run.
5. **Offsets and sizes are never written by hand.** The tool computes them and compares them with `20G1443.tsv`.
6. **`rust/` gets a committed copy, and the main repository checks that it is current.** You already do this with `table.rs`. Every repository still builds alone.
7. **Let Rust test itself against the definitions first.** Generate `request!` and `reply!` calls later, as a trial.
8. **Add a types chapter** generated from the same files. It mirrors the protocol, not the Rust code. The two differ in places that matter (section 7).
9. **Add three missing chapters**: flows and lifetimes, security, and conformance with test vectors.

## 2. What the best specifications do

| Specification | What it does well | Copy it? |
| --- | --- | --- |
| [X11](https://www.x.org/releases/current/doc/xproto/x11protocol.html#requests:CreateWindow) | Each request lists its errors, and each limit names the error it causes. [One chapter](https://www.x.org/releases/current/doc/xproto/x11protocol.html#Connection_Close) says all that happens when a client goes. | Yes. The best model for one routine. |
| [PostgreSQL](https://www.postgresql.org/docs/current/protocol-flow.html) | Flows are in one chapter and [byte layouts](https://www.postgresql.org/docs/current/protocol-message-formats.html) in another. | For flows of several messages, yes. Not for single calls. |
| [D-Bus](https://dbus.freedesktop.org/doc/dbus-specification.html#type-system) | A small set of types with one [summary table](https://dbus.freedesktop.org/doc/dbus-specification.html#id-1.3.8). Its login states are lists of "in this state, on this message, do that" ([auth states](https://dbus.freedesktop.org/doc/dbus-specification.html#auth-states)). | Types and state lists, yes. Its keywords, no. |
| [QUIC, RFC 9000](https://www.rfc-editor.org/rfc/rfc9000#section-1.1) | Concepts first, encodings last. Every frame follows one pattern ([§19.4](https://www.rfc-editor.org/rfc/rfc9000#section-19.4)). | The pattern, yes. |
| [MS-RDPBCGR](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-rdpbcgr/c330f4c8-896f-4d41-983c-aec97fbdbb90) | Says which sections are normative. What each Windows version really does is in [an appendix](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-rdpbcgr/cbe1ed0a-d320-4ea5-be5a-f2eb6e032853). | Yes. The closest to our split between rules and what the vendor does. |
| [RFC 4757](https://www.rfc-editor.org/rfc/rfc4757) | Describes Microsoft's RC4-HMAC as it is deployed, in plain sentences. Outside the boilerplate, the only BCP 14 keyword I found is RECOMMENDED, for the advice not to use it. | It shows that plain description is respectable. |
| [envytools](https://envytools.readthedocs.io/en/latest/todo.html) | Reverse-engineered GPU docs. Gaps are noted where they occur, and one page collects them all. | Yes, for unknowns. |
| [Linux netlink specs](https://docs.kernel.org/userspace-api/netlink/specs.html#compatibility-levels) | YAML files written afterwards for protocols that already existed, with extra schema levels for the oddities of old ones. | The closest precedent for our definition files. |

### The user's checklist

I agree with every item. For a protocol we had designed, the list would be complete. Ours needs six more:

- **Evidence**: how we know each fact.
- **Unknowns**, as a normal part of an entry and not a failure.
- **Who is bound**: which requirement is for a server and which for a client.
- **Ownership**: who releases a port right or a memory region after it was sent.
- **Limits**: longest string, most windows in a list, largest region.
- **Order and timing**: what may overtake what, and how long a client waits.

I disagree with one sentence: that a good specification lets someone write an implementation "without ever looking at the original implementation's source code". It is the right aim, but we can't promise it. RFC 9413 says why: for a deployed protocol, the need to work with what is out there is "a de facto conformance test suite" ([§4.2](https://www.rfc-editor.org/rfc/rfc9413#section-4.2)). So the book should say, for each area, how far it can be trusted.

### The user's three picks

- **D-Bus for serialization: half agree.** Its type tables are good. But it says of its own keywords that "the document could use a serious audit", and that a new implementation "will probably require looking at the reference implementation" ([introduction](https://dbus.freedesktop.org/doc/dbus-specification.html#introduction), [stability](https://dbus.freedesktop.org/doc/dbus-specification.html#stability)). MIG also packs data in its own way. For types, X11 and TLS are closer to what we need.
- **PostgreSQL for splitting formats from flows: agree, with a limit.** PostgreSQL has few messages and long conversations. We have 185 documented routines, and most are one call with at most one answer. Splitting those would send the reader to two pages for one fact. Split only what spans several routines.
- **Wayland for machine-readable definitions: agree with the idea, not the format.** Wayland's XML is written by the people who design the protocol. It has no replies, no Mach ports, and no place for evidence.
- **Missing from the list: MS-RDPBCGR and X11.** For our case I would put these two first.

## 3. BCP 14 for a protocol we did not design

BCP 14 is two documents, RFC 2119 and RFC 8174. Four points matter most to us:

- Keywords are to be used "with care and sparingly", only "where it is actually required for interoperation or to limit behavior which has potential for causing harm" ([RFC 2119 §6](https://www.rfc-editor.org/rfc/rfc2119#section-6)).
- They "must not be used to try to impose a particular method on implementors" (same section).
- Text can be normative without them, and they have their special meaning only in capitals ([RFC 8174 §2](https://www.rfc-editor.org/rfc/rfc8174#section-2)). So a plain "must" is an ordinary word.
- SHOULD needs its reason. The IESG's 2025 statement suggests "You SHOULD do X because if you don't, you get Y", and says SHOULD is wrong when it only avoids committing to a MUST ([statement](https://datatracker.ietf.org/doc/statement-iesg-statement-on-clarifying-the-use-of-bcp-14-key-words/)).

The book has no keyword in capitals today. It has "must" in lowercase 17 times. Each needs a look: some may be requirements in disguise.

### Whom a MUST binds

| Role | Meaning | Bound? |
| --- | --- | --- |
| **Compatible server** | A program that Big Sur's own SkyLight, unmodified, can use as its WindowServer. | Yes. Most rules are for it. |
| **Compatible client** | A program that sends these messages itself, without SkyLight. | Yes, where Big Sur refuses anything else. |
| **Big Sur** | Apple's SkyLight and WindowServer, build 20G1443. | Never. It is described in the present tense. |
| **Our server** | Sugarplum. | Its notes contain no requirements. It is one attempt at a compatible server. |

"Big Sur MUST send 0x30007" is always wrong. Big Sur *sends* it.

### What evidence a keyword needs

| What we know | Strongest keyword |
| --- | --- |
| It broke in a run when it was not done. `[run]` | MUST |
| Apple's code refuses anything else, or relies on it. `[binary]` | MUST |
| Apple's public headers promise it. `[public]`, a new tag | MUST |
| We saw it in every sample and know no more. `[mac]` | SHOULD, with the reason "what happens otherwise is not known" |
| We concluded it. `[inferred]` | SHOULD, and only if a mistake would hurt. Otherwise list it as an unknown. |
| A client went on without it in a run. `[run]` | MAY leave it out |

**Judgment**: this table is ours to set. I found no RFC that ties keywords to evidence. Their authors decide what their protocol requires, so they don't need to.

Two cases need care:

- **Error codes.** A server has to refuse a bad request. Whether the client cares about the exact code is mostly unknown. So write: "MUST refuse it, and SHOULD use status 1001, as Big Sur does." QUIC is similarly relaxed about which code is sent ([§11](https://www.rfc-editor.org/rfc/rfc9000#section-11)).
- **A rule that rests on a deduction.** `formats.md` says a server that replaces a window's pixels "has to change the generation", and tags it `[inferred]`. That is a SHOULD until a run shows stale pixels.

### Rules for authors

1. Name who is bound: "A server MUST ...".
2. Say in the next sentence what goes wrong otherwise.
3. End with the evidence tag.
4. One requirement for each bullet, with an anchor, so that a test can point to it.
5. Never use a keyword for Big Sur.
6. If you can't say what breaks, it is not a MUST.
7. Don't repeat a general rule in an entry. Link to it.

### Where keywords must not appear

The IESG statement names abstracts, examples, diagrams, captions and most appendices. For us: the introduction, the guide, examples, diagrams, field tables, "What Big Sur does", "Not known", "Our server", and all appendices. The guide chapter "Connecting" ends with four rules for a server. Move them to the flows chapter and link to them.

### Text for the conventions page

> **Which parts are requirements.** The lists headed "Requirements" in the Reference are normative. So is the chapter "Messages and errors". Everything else explains.
>
> The key words "MUST", "MUST NOT", "REQUIRED", "SHALL", "SHALL NOT", "SHOULD", "SHOULD NOT", "RECOMMENDED", "NOT RECOMMENDED", "MAY", and "OPTIONAL" in this document are to be interpreted as described in BCP 14 [RFC2119] [RFC8174] when, and only when, they appear in all capitals, as shown here.
>
> **Whom they bind.** Apple designed this protocol and publishes nothing about it. This book can't tell Apple's software what to do, so no requirement is about it. A requirement is for a *compatible server*, which Big Sur's own SkyLight can use as its WindowServer, or for a *compatible client*, which sends these messages itself. Requirements are our conclusions about what such a program needs in order to work. Each one ends with how we know.

The second paragraph is the exact text of RFC 8174, with links to add. wayland-protocols asks for the keywords in lowercase ([README](https://github.com/gitlab-freedesktop-mirrors/wayland-protocols/blob/main/README.md)). Don't follow that: it clashes with RFC 8174.

## 4. The structure of the book

### What is wrong today

- **`formats.md` mixes two things.** Regions, property lists and the event stream are formats. "Connecting", "Wakeup" and "Window backing" are flows.
- **`evidence.md` holds rules.** The semaphore rule is there, for one. A server author would not look in an appendix for it.
- **Connecting is told three times**, in the guide, `formats.md` and `evidence.md`, and they differ on which call comes first.
- **A rule for all window routines sits on an index page** (`windows.md`), and it is about our server.
- **There is no home for** lifetimes, states, security, conformance or versions.
- **Errors are thin.** By a rough text search, 49 of 185 entries mention an error outside the "Our server" note.

### The structure I propose

```text
Introduction                      what this covers, and how far to trust it
# Guide                           the story; no keywords
  The big picture / Anatomy of a message / Connecting / (later chapters)
# Reference
  Conventions                     overview.md + reading.md + the text of section 3
  Messages and errors             wire-rules.md
  Types                    NEW    generated: ids, enums, flags, structures
  Formats                         regions, property lists, event stream, shared pages
  Flows and lifetimes      NEW
    Connecting                    the one full account
    What lives how long           connections, windows, ports, memory
    Holding back updates          the semaphore
    Drawing into server memory    from "Window backing"
    Events                        wakeup, then fetch
  Routines                        the pages you have today
  Routines by id                  generated
  Conformance and test vectors NEW
  Security considerations  NEW
# Appendices
  How we know                     evidence.md without the rules
  Known unknowns                  generated from the entries, plus the issues of #109
  Recorded but not typed
  Builds of macOS          NEW    short
  Keeping this current
```

**Flows** hold what spans several routines. Each has the messages in order, a small diagram, what each side waits for, and what happens when a step fails. Put the normal path first and the failures after it.

**State machines**: we know enough for three. They are a connection (requested, open, gone), a window (made, ordered in, ordered out, released), and a connection's update hold (a count). Write each as a table of state, message and result, as D-Bus does. Add a diagram only to help. QUIC calls its own diagrams "largely informative" and allows any state machine that behaves the same ([§3](https://www.rfc-editor.org/rfc/rfc9000#section-3)).

**Lifetimes** need one table. A first version, only from our pages and code:

| Thing | Starts | Ends | What goes with it |
| --- | --- | --- | --- |
| Connection | `NewConnectionPort` | When the client's send right is gone. Our relay learns it from a no-senders notification. `[run]` | Our server drops its windows, menu bar and key focus. **Gap:** what Big Sur drops. |
| Window | `CreateWindow` | `TerminateWindow` | "What the server keeps for it goes." **Gap:** whether ids are used again. |
| State page | The reply to `CreateWindow` | **Gap** | The right is `MOVE_SEND`, so it is the client's to release. |
| Semaphore right | `ReenableUpdateForConnectionSync` | When the server has signaled it. `[binary]` | Nothing |
| Space of a connection | `SpaceCreate` with option bit 0 | With the connection. `[binary]` | **Gap** |

**Error behavior** goes in two places. Rules for every routine stay in "Messages and errors". An entry lists only its own errors, in the order they are checked.

Two rules are missing there and are worth adding:

- **Big Sur's stubs write a status even for one-way routines.** The recorded "reply" of one-way 29225 is a full 36-byte message. "One-way" is about the request: it has no reply port, so nothing is sent back.
- **An id alone does not say what a message is.** 29463 is the request `CreateWindow` and also the reply to 29363, `SetTrackingAreaEnabled`. A decoder needs the direction too.

## 5. The ideal entry

### The mockup

Good, and worth keeping: separate request and reply, the byte strip, short field names, and collapsed examples that show the whole message.

What to change:

1. **One mark for two claims.** "Unknown, always 0" has the "seen on macOS" mark. The value was seen. The meaning is unknown. Use a "Seen" column for values and counts, and let the evidence mark cover only the meaning.
2. **"Always" hides its limits.** Write "0 in all 80". Dock's windows show why (section 11).
3. **Missing parts**: errors, requirements, what is not known, and who owns the ports and memory afterwards. Without them a server author can parse the message but not answer it.
4. **Emojis can't be searched**, and only a hover text explains them. Keep them on screen. Write `[mac]` in the source and give each emoji a text label for screen readers. The colors of the strip have the same problem.
5. **Two sets of names.** The byte view says "Layer backing" and "Unknown", the Rust view says `extra` and `one`. Use one name everywhere. Name an unknown field after its offset: `unknown_72`.
6. **The Rust view is one implementation.** Label it "In our code".
7. **No room yet** for messages of variable length, one-way calls, or calls that wait on a semaphore.

### The order of an entry

1. Name. Then id, port, sizes, kind of call and samples.
2. One sentence on what it does.
3. Request table, then reply table: offset, field, type, meaning, seen, evidence.
4. Errors, in the order they are checked.
5. What Big Sur does.
6. Requirements.
7. Not known.
8. Our server, set apart as today.
9. Collapsed: recorded example, and "In our code".

Leave out a part that is empty, except "Not known" when a field is unknown.

### The two entries, rewritten

My test tool generated these from the definitions in section 6. The "Our server" note stays hand-written in the page.

**CreateWindow**

````markdown
## CreateWindow

`29463` · connection port · request 76 bytes · reply 68 bytes · 80 samples

Makes a window. It stays off screen until it is ordered in.

### Request

| At | Field | Type | Meaning | Seen | Evidence |
| ---: | --- | --- | --- | --- | --- |
| 28 | `shape` | [Region](../types.md#region), out of line | The window's first shape. |  | [mac] |
| 52 | `backing` | [BackingType](../types.md#backingtype) | How the window's pixels are kept. | 2 in 48, 5 in 32; `dock`: 3 in all 3 | [binary] |
| 56 | `shape_size` | u32 | Byte count of `shape`. |  | [mac] |
| 60 | `flags` | u32 | **Unknown.** Options. The stub masks them into the flags of `WSWindowCreate`. No bit is decoded. | 0x94 in 40, 0 in 32, 0x20d in 8; `dock`: 0 in 2, 0x1 in 1 | [binary] |
| 64 | `tags` | [WindowTags](../types.md#windowtags) | The new window's tags. | 0 in all 80; `dock`: 0x6000000011200 in 1, 0x80000000801400 in 1, 0x80020000801000 in 1 | [binary] |
| 72 | `unknown_72` | u32 | **Unknown.** Goes to the window's layer backing (`WSCALayerBackingInitialize`). | 0 in all 80; `dock`: 0 in all 3 | [binary] |

### Reply

| At | Field | Type | Meaning | Seen | Evidence |
| ---: | --- | --- | --- | --- | --- |
| 28 | `state` | memory entry, `MOVE_SEND` | The window's state page, 0x28 bytes. Its first `u32` is a [backing generation](../flows/drawing.md). |  | [binary] |
| 48 | `window` | [WindowId](../types.md#windowid) | The new window. |  | [mac] |
| 52 | `owner` | [ConnectionId](../types.md#connectionid) | The connection that the request came on. |  | [mac] |
| 56 | `unknown_56` | u32 | **Unknown.** | 0x30007 in all 80; `dock`: 0x30007 in all 3 |  |
| 60 | `unknown_60` | u32 | **Unknown.** Comes from the window. Probably its resolution as a whole number. | 1 in all 80; `dock`: 1 in all 3 | [inferred] |
| 64 | `color_space` | [ColorSpaceId](../types.md#colorspaceid) | The window's color space. | 0xdf7d28d9 in all 80; `dock`: 0 in all 3 | [mac] |

### Errors

After the checks that [every request](../messages.md#errors) goes through, in this order:

| Status | When | Evidence |
| ---: | --- | --- |
| 1001 | `backing` is not a value that [BackingType](../types.md#backingtype) lists. This is checked before `shape`. | [binary] |
| 1000 | `shape` has no bytes, or is not a region. The 12-byte empty region is fine. | [binary] |

### What Big Sur does

- In `paired`, flags, backing type and shape went together: 0x94 with type 2 and 1280×24, 0x20d with type 2 and 1×1, 0 with type 5 and an empty region. The recordings kept the bytes of 60 of the 80 shapes. Dock's three windows do not follow this: all have type 3 and 1280×800, with flags 0 or 0x1. [mac]
- All 40 windows made with flags 0x94 had an alpha channel. The 8 made with 0x20d had none, and their apps then asked for one. [mac]
- A later [ShapeWindow](#shapewindow) sets the real frame of a window that starts out 1×1 or empty. [mac]
- The client looks at the first word of the state page before each drawing. If it has changed, the client asks for the pixels again. [binary]

### Requirements

- <a id="createwindow-state-page"></a>A server **MUST** send a memory entry that the client can map, of at least 0x28 bytes. The client reads the page before each drawing. [binary]
- <a id="createwindow-new-generation"></a>A server **SHOULD** change the first word of the state page when it replaces the window's pixels. Otherwise the client goes on drawing into the old ones. [inferred]
- <a id="createwindow-same-constants"></a>A server **SHOULD** send 0x30007 and 1 in the two unknown words. Every sample has them. What a client does with other values is not known. [mac]
- <a id="createwindow-empty-region"></a>A client **MUST** send an empty shape as the 12-byte empty region, not as no bytes. The server answers no bytes with 1000. [binary]

### Not known

- What the flags do.
- Whether the shape's coordinates are relative to the window or the desktop. Every shape started at (0, 0).
- How the server picks the color space. Some windows in `goal27-mig-status-items` got 0 too.
- The other 36 bytes of the state page.

> **Our server:** recorded. The window, its id and its owner are real; 0x30007, 1 and the color space are constants. Flags 0x94 give the window alpha, any other value does not. The state page is zeroed and writable by the client. [#114](https://github.com/SugarplumProject/sugarplum/issues/114).

<details>
<summary>Example: a menu bar window, recorded on Big Sur</summary>

(from vectors/CreateWindow.toml, split by field as in the mockup)
</details>
````

Gaps I marked in it, beyond those listed under "Not known":

- "It stays off screen until it is ordered in" has no evidence tag on the page today.
- No page says which SkyLight function sends it.
- No page says when the client may release the state page.

**ReenableUpdateForConnectionSync**

````markdown
## ReenableUpdateForConnectionSync

`29238` · connection port · request 64 bytes · one-way, no reply, but the client waits on a semaphore · 279 samples

Lets the connection's window updates reach the screen again, after [DisableUpdateForConnection](#disableupdateforconnection).

### Request

| At | Field | Type | Meaning | Seen | Evidence |
| ---: | --- | --- | --- | --- | --- |
| 28 | `coalescing_port` | port, `MOVE_SEND` | The port given to `SLSReenableUpdateTokenCoalescing`. The server coalesces the connection's visual updates on it. | Null in all 72 samples that were decoded. | [binary] |
| 40 | `semaphore` | semaphore, `MOVE_SEND` | Made by the client, which waits on it. |  | [binary] |
| 60 | `seed` | [UpdateSeed](../types.md#updateseed) | The highest seed given to `SLSReenableUpdateTokenWithSeed` since the last call, or 0. |  | [binary] |

### What Big Sur does

- There is no reply, but the call is synchronous. The client's thread, usually the main one, waits until the server signals the semaphore, for at most one second. [binary]
- If the call turns updates back on, Big Sur signals after session notification 0x130. Otherwise it signals at once. [binary]
- Notification 0x130 means that the update has reached the screen. [inferred]
- Apps sent it as often as [DisableUpdateForConnection](#disableupdateforconnection): 279 times each. [mac]

### Requirements

- <a id="reenableupdateforconnectionsync-signal-once"></a>A server **MUST** signal the semaphore exactly once for each request, within one second. Otherwise the app stops for one second, with no error and nothing in a log. [run]
- <a id="reenableupdateforconnectionsync-release-right"></a>A server **MUST** release the semaphore right after it signals. Otherwise the server keeps one more port right for every request. [run]
- <a id="reenableupdateforconnectionsync-null-semaphore"></a>A server **MUST** accept a semaphore that is null or dead, and skip the signal. Big Sur does. The client may have nothing to wait on. [binary]
- <a id="reenableupdateforconnectionsync-signal-after-update"></a>A server **SHOULD** signal only when the update is on screen, if the call turned updates back on. The app takes the signal to mean that its changes can be seen. [inferred]
- <a id="reenableupdateforconnectionsync-signal-at-exit"></a>A server **SHOULD** signal every semaphore it still holds before it shuts down. Otherwise each waiting app stops for up to one second. [binary]

### Not known

- What the seed is compared with, and what the server does with it.
- What Big Sur does with the semaphore when it refuses the request.

> **Our server:** stored. Lowers the count of [DisableUpdateForConnection](#disableupdateforconnection) and has the relay signal the semaphore at once, because drawing is not held back. The first port and the seed are not used.
````

The first line now says "but the client waits on a semaphore". That is the most important fact about this call, and "one-way" alone hides it.

## 6. The definition files

**Decided by the user**: definition files are the common source of truth, and they live in a folder of the `skylight-protocol` repository, next to the book. This section covers the rest: the format, what is generated, the conversion, and how `rust/` gets them.

### What a test version showed

I built a small one in the scratchpad: 8 types, 3 routines and a tool of about 160 lines.

- **It found a real mistake at once.** The page says `CreateWindow`'s tags are "0 in every sample". My first draft claimed the same for Dock. The check against the recorded bytes refused it: Dock makes three windows, and each has different tags.
- **The layout rules hold.** Order and type alone give the offsets the book states, in 243 of the 244 messages that have rows. In the one exception, the book leaves out a field (section 11).
- **Apple's own tool agrees.** I wrote matching `.defs` files and ran Apple's `mig`. It put every field of `CreateWindow` and `ReenableUpdateForConnectionSync` at the same offset, and gave the same sizes.
- **The checks fire.** I put in five faults: a wrong type, a MUST on an inference, a wrong count, a misspelled key and a missing tag. Each was caught.
- **The book still builds alone.** mdBook made two chapters straight from the definitions, with a preprocessor of about 15 lines. The links to the types worked, and an "Our server" note written by hand stayed in place.

One warning from other projects: **prose dries up in definition files.** In the kernel's [rt-link spec](https://github.com/torvalds/linux/blob/master/Documentation/netlink/specs/rt-link.yaml), written for an old protocol, I counted 14 `doc:` lines for 795 names. In [xcb's XML](https://github.com/gitlab-freedesktop-mirrors/xcbproto/blob/master/src/xproto.xml), 49 of 120 requests have documentation, and 29 of those contain a "TODO". So never require a text just to fill a slot, and keep long explanations in the book.

### The format

What each existing format can express:

| Need | Kaitai | MIG `.defs` | xcb XML | Wayland XML | CDDL | Our own |
| --- | --- | --- | --- | --- | --- | --- |
| Request with its reply | no | yes | yes | no replies | no | yes |
| One-way calls | no | `simpleroutine` | leave out the reply | every call | no | yes |
| Mach ports, out-of-line memory | no | **yes** | file descriptors only | file descriptors only | no | yes |
| Strings and arrays of any length | yes | yes | yes | yes | yes | yes |
| Named types, enums, flags | yes | types only | yes | enums, flags | types | yes |
| Unknown fields | leave out `id` | no | no | no | no | yes |
| Evidence, samples | only as custom keys | no | no | no | no | yes |
| Apple's name beside ours | `-orig-id` | no | no | no | no | yes |
| Errors | no | no | yes | per interface | no | yes |
| Text with links | yes | comments | yes | yes | comments | yes |

- **[Kaitai Struct](https://doc.kaitai.io/user_guide.html)** comes closest in spirit. It ignores keys that start with `-`, so evidence would fit ([§4.16.2](https://doc.kaitai.io/user_guide.html#orig-id)). But it describes one block of bytes, not a call. Its guide offers writing only for Java and Python ([serialization](https://doc.kaitai.io/serialization.html)).
- **MIG `.defs`** says the layout perfectly and nothing else. Apple's own source was very likely such a file **(judgment)**. Use it as a check, not as the source.
- **[CDDL](https://www.rfc-editor.org/rfc/rfc8610)** is for CBOR and JSON data. It does not fit.
- **netlink YAML** has the right idea but describes netlink's attributes.

So it has to be a small format of our own. Which syntax?

| Syntax | For | Against |
| --- | --- | --- |
| **TOML** | Comments, hex numbers and long strings ([spec](https://toml.io/en/v1.0.0)). Python reads it [without extra packages](https://docs.python.org/3/library/tomllib.html). You know it from Cargo. One line for each fact gives clean diffs. | Deep nesting gets ugly. |
| YAML | Compact, and the kernel's choice. | Indentation carries meaning. Python needs a package. |
| KDL | The nicest nesting. | Python needs a package. The format changed between versions 1 and 2 ([README](https://github.com/kdl-org/kdl)). |
| JSON | Every tool reads it. | No comments, no long strings. Unpleasant by hand. |

**Recommendation: TOML, one file for each routine and each type.** That removes TOML's weakness: the file is the routine, so nothing nests deeply. It also gives each routine its own history in Git. Editors can check TOML against a JSON schema through [Taplo](https://taplo.tamasfe.dev/configuration/developing-schemas.html). Leave that for later, because the tool already checks more.

What a review looks like when we learn something new:

```diff
 name = "backing"
 type = "BackingType"
 seen.paired = [[2, 48], [5, 32]]
+seen.dock = [[3, 3]]
```

### Rules of the format

- **No offsets and no sizes in the file.** The tool works them out and compares the total with `20G1443.tsv`. A number that is written twice can be wrong once.
- **`unknown = "..."` takes the place of `name` and `meaning`.** The tool names the field `unknown_72`. Kaitai has the same rule: an attribute of unknown purpose must have no id, and padding known to be unused must have one ([style guide §6.1](https://doc.kaitai.io/ksy_style_guide.html#attr-id)).
- **`seen` holds values and counts, by recording.** The tool writes "0 in all 80". Nobody types "always".
- **`evidence` covers only the meaning.** A field with no known meaning has no tag.
- **`[ShapeWindow]` in a text is a link**, and `(flow:drawing)` points to a flow. The tool finds the page. It should fail if there is none; my test version does not check that yet.
- **A key that the tool does not know is an error.**
- **The file describes Big Sur and requirements only.** Nothing about our server, and nothing about Rust.

### What goes where

| In the definitions | In the book's Markdown | In `rust/` only |
| --- | --- | --- |
| Ids, ports, fields, types, values, names | Guide chapters | How our server behaves |
| Values seen, with counts | Flows, lifetimes, security | Which module a message is in |
| Errors and their order | The order of a page and its introductions | Which codec reads a field |
| Facts and requirements of one routine, up to about three sentences each | "Our server" notes and their issue links | Which messages are written by hand |
| Unknowns | How we know, at length | Relay handles, unit types, limits |

A page then says `{{routine CreateWindow}}` where the entry goes, with the "Our server" note below it.

### What it generates

So, to the user's question whether parts of the book will be generated: yes. The entries, strips, types, index and list of unknowns. The guide and the flows stay hand-written.

| Output | When | Notes |
| --- | --- | --- |
| Entries, types, byte strips | First | By a preprocessor while mdBook builds. Nothing generated is committed in the book. |
| Routines by id, known unknowns, "used by" lists | First | The index and the unknowns are pages in `src/` today. |
| Checks against the TSV, the fixtures and the recordings | First | Recordings are not in Git, so that check runs only where they exist. |
| `protocol.json` for Rust | Second | Resolved: offsets, sizes, values, vectors. |
| Rust tests | Second | See below. |
| Rust `request!` and `reply!` calls | Third, on trial | One crate first. |
| `.defs` for `mig` | Optional | An independent check of the layout, on macOS only. |

### Rust: generate the macro calls, or replace the macros?

The message crates have 174 `request!` and 36 `reply!` calls. 11 requests and about 20 replies are written by hand.

| | Generate the macro calls | Replace the macros |
| --- | --- | --- |
| Generator | Small. My test wrote `SetWindowLevel` with the same fields and types as our file. | Large. It has to write every type and its reading and writing code. |
| Size check at compile time | Stays | Has to be built again |
| Reading the code | As today | Much more code to read |
| Stopping again | Easy: keep the files and delete the generator | Hard |
| Gain | One source for docs and fields | Also removes the 716 lines of `macros.rs` |

**Recommendation**: generate the macro calls, and only after the tests. The macros are already short, so generated code saves little typing. The gain is that the docs can't drift apart from the book. Tests give most of the safety at less cost.

**The hand-written messages stay by hand.** They have ports in the request, errors of their own, or a shape that differs from the wire. The definitions still describe them. Three tests hold them to it: the size, the bytes of each vector, and that no message is missing. Keep the list of hand-written messages in `rust/`.

**Types stay by hand too.** They have behavior, such as an order or a parser. Generate a test instead: `WindowTags::PREVENTS_ACTIVATION` is bit 16, and so on.

### The conversion

What a script can take over, measured:

| Part | Source | Result |
| --- | --- | --- |
| Ids, ports, sizes | TSV and pages | All 185 entries, with no difference between the two. |
| Fields, types, evidence | The book's tables | All 588 rows parse. |
| Field names | `request!` calls | All 174 match an entry. In 126 of them each field matches one row, which gives 208 names. |
| Values seen | The tables' text | 192 rows say "in every sample". 26 have counts and need a careful pattern or a hand. |
| Facts | The bullets | 171 of 190 have exactly one tag. 17 have several and must be split by hand, and 2 have none. |
| Errors, requirements, unknowns | Prose | By hand |

I could compare 140 requests of fixed size between the Rust types and the book. All agree. (My script flagged `KeyEquivalent`, but that was its own wrong guess about the type's size.)

**Where sources disagree, the script must not choose.** It writes both values into a list with the file and line of each, and a person settles it against the recording or the binary. Expect four kinds:

1. A count or "every sample" that a recording contradicts. The recording wins.
2. A field that one side lacks.
3. A meaning that only one side knows. A script can't find this. Print both texts side by side and read them.
4. A name. Choose once, in the types chapter.

**Move one page at a time.** Pages with and without definitions work in the same book. Start with `windows/attributes.md`. In the commit that moves a page, its hand-written tables go, so no fact is ever kept twice.

### The folder, and how to keep it movable

```text
skylight-protocol/
  20G1443.tsv
  book.toml, src/              the book
  definitions/
    README.md                  the format, on one page
    types/WindowId.toml ...
    routines/windows/CreateWindow.toml ...
    vectors/CreateWindow.toml ...
    tool/defs.py               check, export, and the text for the book
```

Do these six things now. Each is cheap today and annoying to add later:

1. **Nothing in the folder points out of it.** No paths to the book's pages, only `[Name]` and `flow:drawing`. The preprocessor, which belongs to the book, knows which page those are on. (My first draft of `CreateWindow` had a path to a book page in it. It was easy to write by accident, so let the tool refuse `../`.)
2. **The tool takes every path as an argument**, including the TSV's. The TSV can stay where it is, because the main repository's Justfile already names that path.
3. **The folder has its own `README.md`**, so the format is explained without the book.
4. **The exported file has a format number.** Then a reader can refuse a version it does not know.
5. **Rust reads only the exported copy**, never the folder. A move then changes one path in the main repository and nothing in `rust/`.
6. **Give each type and requirement a name that does not depend on a page.** Links from outside stay valid.

Git can then split the folder off with its history (`git subtree split`; I did not try it on this repository).

**The signs that it is time to move it:**

- A project that is not ours wants to use the definitions. This is why xcb-proto is separate: "to allow reuse by other projects, such as additional language bindings, protocol dissectors, or documentation generators" ([README](https://github.com/gitlab-freedesktop-mirrors/xcbproto/blob/master/README.md)).
- Something needs a fixed version of the definitions while the book moves on.
- People who don't work on the book change the definitions.

The size of the folder is not a sign.

### How `rust/` gets them and still builds alone

| Way | Builds alone? | Judgment |
| --- | --- | --- |
| **A committed copy, with a check** | Yes | **Recommended.** You do this today: `table.rs` is generated from the TSV and committed, and the main repository's checks run `--check-rust` on it. |
| A nested submodule | Only after a recursive clone | A second pin of the same repository, which can differ from the first. [wayland-rs](https://github.com/Smithay/wayland-rs/blob/master/.gitmodules) does it, but it is not itself part of a larger repository. |
| A flake input | Not with plain Cargo | The version hides in `flake.lock`, where Cargo and editors don't see it. |
| A published crate | Needs the network once | Right when others use it. For us it means a release for every fact. |

[x11rb](https://github.com/psychon/x11rb/blob/master/README.md) is the precedent. It keeps the generated Rust in its repository, so users don't need the generator. Its [CI](https://github.com/psychon/x11rb/blob/master/.github/workflows/CI.yml) runs the generator again and fails if anything changed.

In detail:

1. `defs.py export` writes `protocol.json` with all offsets worked out. My test version does this.
2. A copy is committed in `rust/crates/skylight-protocol/meta/`. Rust's tests read only that copy. So `rust/` builds and checks alone, also without Python.
3. The main repository gets `just sync-protocol`, which writes the copy again. Its own checks fail if the copy is old, right next to the `--check-rust` line.
4. If Rust code is generated later, its generator lives in `rust/` and reads the same copy.

What one new fact costs is the same as today: a commit in `skylight-protocol`, one in `rust/`, and the two pins. If the fact changes nothing that Rust reads, such as a sentence, the export stays the same and `rust/` needs no commit. For that, leave prose out of `protocol.json` until macro calls are generated.

One change is needed for the book: its dev shell has no Python today. Add `python3` to `skylight-protocol/flake.nix`.

### The definitions, in full

All five passed the checks against `20G1443.tsv` and the recorded calls in two fixtures.

`definitions/types/WindowId.toml`

```toml
kind = "id"
wire = "u32"
apple = { name = "CGWindowID", source = "public", where = "CGWindow.h" }
summary = "Names a window. The number is good in the whole login session, not only on the connection that made the window."
evidence = "public"

[[value]]
value = 0
name = "NONE"
meaning = "No window. Apple's name is `kCGNullWindowID`."
evidence = "public"

[[value]]
value = 3
name = "MENU_BAR"
meaning = "The menu bar, which the server owns."
evidence = "mac"

[[fact]]
text = "The server's own windows are 2, 3, 4 and 6. [GetWindowOwner] gives 0 as their owner."
evidence = "mac"

[[fact]]
text = "Clients asked for the owner of window 0xffffffff in 8 samples, and got status 1000 each time."
evidence = "mac"

[life]
made_by = "The server, in the reply to [CreateWindow]."
ends_with = "[TerminateWindow]."
after = "An app that asked [GetWindowRightHolder] about a window it had just closed got status 1000, in all 8 samples."
evidence = "mac"

[[rule]]
id = "not-zero"
who = "server"
level = "MUST NOT"
text = "give a window the id 0"
why = "Apple's public API uses 0 for no window."
evidence = "public"

[[rule]]
id = "no-quick-reuse"
who = "server"
level = "SHOULD NOT"
text = "give a new window the id of one that has just closed"
why = "Apps still ask about a window after they close it. With a reused id they would get the answer for another window."
evidence = "mac"

[[unknown]]
text = "Whether Big Sur ever uses an id again. In two recordings the ids went up by one: 64 to 70, and 71 to 73."

[[unknown]]
text = "What happens to a window when its connection closes and the client never sent [TerminateWindow]."
```

`definitions/types/WindowTags.toml`

```toml
kind = "flags"
wire = "u64"
apple = { name = "CGSWindowTagBit", source = "community", where = "NUIKit/CGSInternal, CGSWindow.h" }
summary = "Properties of a window that are on or off, one bit each. The low word comes first."
evidence = "mac"

[[value]]
bit = 7
name = "MOVES_WITH_PARENT"
meaning = "The window has a parent in a movement group. The server sets the bit with the first parent and clears it with the last."
evidence = "binary"

[[value]]
bit = 9
name = "IGNORES_EVENTS"
meaning = "The window takes no events. A press in it does not take the key focus away."
evidence = "binary"

[[value]]
bit = 11
name = "STICKY"
meaning = "The window is in every Space, unless bit 42 is set too."
evidence = "binary"

[[value]]
bit = 15
name = "AVOIDS_ACTIVATION"
apple = "SLSSetAvoidsActivation"
meaning = "Has a say in how a click activates the app."
evidence = "binary"

[[value]]
bit = 16
name = "PREVENTS_ACTIVATION"
apple = "SLSSetPreventsActivation"
meaning = "Has a say in how a click activates the app. Set on every nonactivating panel."
evidence = "binary"

[[value]]
bit = 19
name = "DEFER_ORDERING"
apple = "SLSSetDeferOrdering"
meaning = "Has a say in how a click activates the app."
evidence = "binary"

[[value]]
bit = 20
name = "DEFER_ACTIVATION"
apple = "SLSSetDeferActivation"
meaning = "Has a say in how a click activates the app."
evidence = "binary"

[[value]]
bit = 21
name = "IGNORE_AS_FRONT_WINDOW"
apple = "SLSSetIgnoreAsFrontWindow"
meaning = "Has a say in how a click activates the app."
evidence = "binary"

[[value]]
bit = 36
unknown = "[CopyWindowsWithOptionsAndTags] lists such a window only with option 0x10."
evidence = "binary"

[[value]]
bit = 42
unknown = "Cancels bit 11. More rules for user Spaces apply, which are not read."
evidence = "binary"

[[value]]
bit = 44
unknown = "The window is in every Space, whatever bits 11 and 42 say. [CopyWindowsWithOptionsAndTags] lists it only with options 0x2 and 0x200."
evidence = "binary"

[[value]]
bit = 49
unknown = "With option 0x80000000, [CopyWindowsWithOptionsAndTags] lists such a window without checking its owner."
evidence = "binary"

[life]
made_by = "Given in [CreateWindow], changed with [SetWindowListTags]. Bit 7 is the server's."
ends_with = "The window."
evidence = "binary"

[[rule]]
id = "keep-unknown-bits"
who = "server"
level = "SHOULD"
text = "keep the bits it does not know, and return them in [GetWindowTags]"
why = "A client could set a bit and read it back. No run has shown that one does."
evidence = "inferred"

[[fact]]
text = "The community header's names fit bits 7, 9, 11, 15, 16, 19, 20 and 21. They do not fit 42 and 44, so its names for bits 32 and up are only hints."
evidence = "inferred"

[[unknown]]
text = "The other 52 bits. Dock sets 10, 12, 23, 41, 50 and 55 on windows it makes."
```

`definitions/types/BackingType.toml`

```toml
kind = "enum"
wire = "u32"
apple = { name = "CGWindowBackingType", source = "public", where = "CGWindow.h" }
summary = "How a window's pixels are kept."
evidence = "public"
other_values = "Status 1001."
other_values_evidence = "binary"

[[value]]
value = 2
name = "BUFFERED"
apple = "kCGBackingStoreBuffered"
meaning = "Buffered. The only type that AppKit's header does not mark as deprecated."
evidence = "public"
seen.paired = 48

[[value]]
value = 3
unknown = "Taken by the server. No public name. Seen only on Dock's windows."
evidence = "binary"
seen.dock = 3

[[value]]
value = 5
unknown = "Taken by the server. No public name. In `paired` it always came with flags 0."
evidence = "binary"
seen.paired = 32

[[fact]]
text = "Apple's public header also names 0 (`kCGBackingStoreRetained`) and 1 (`kCGBackingStoreNonretained`). [CreateWindow] refuses both."
evidence = "binary"

[[unknown]]
text = "How 2, 3 and 5 differ. SkyLight's creation path treats 5 and 6 as cases of their own, but the server's stub refuses 6."
```

`definitions/routines/windows/CreateWindow.toml`

```toml
id = 29463
port = "connection"
samples = { paired = 80, dock = 3 }
summary = "Makes a window. It stays off screen until it is ordered in."

[[request]]
name = "shape"
type = "Region"
in = "memory"
meaning = "The window's first shape."
evidence = "mac"

[[request]]
name = "backing"
type = "BackingType"
meaning = "How the window's pixels are kept."
evidence = "binary"
seen.paired = [[2, 48], [5, 32]]
seen.dock = [[3, 3]]

[[request]]
name = "shape_size"
type = "u32"
size_of = "shape"
meaning = "Byte count of `shape`."
evidence = "mac"

[[request]]
name = "flags"
type = "u32"
unknown = "Options. The stub masks them into the flags of `WSWindowCreate`. No bit is decoded."
evidence = "binary"
hex = true
seen.paired = [[0x94, 40], [0, 32], [0x20d, 8]]
seen.dock = [[0, 2], [0x1, 1]]

[[request]]
name = "tags"
type = "WindowTags"
meaning = "The new window's tags."
evidence = "binary"
seen.paired = [[0, 80]]
seen.dock = [[0x6000000011200, 1], [0x80000000801400, 1], [0x80020000801000, 1]]

[[request]]
type = "u32"
unknown = "Goes to the window's layer backing (`WSCALayerBackingInitialize`)."
evidence = "binary"
seen.paired = [[0, 80]]
seen.dock = [[0, 3]]

[[reply]]
name = "state"
type = "memory entry"
in = "port"
right = "MOVE_SEND"
meaning = "The window's state page, 0x28 bytes. Its first `u32` is a [backing generation](flow:drawing)."
evidence = "binary"

[[reply]]
name = "window"
type = "WindowId"
meaning = "The new window."
evidence = "mac"

[[reply]]
name = "owner"
type = "ConnectionId"
meaning = "The connection that the request came on."
evidence = "mac"

[[reply]]
type = "u32"
unknown = ""
seen.paired = [[0x30007, 80]]
seen.dock = [[0x30007, 3]]

[[reply]]
type = "u32"
unknown = "Comes from the window. Probably its resolution as a whole number."
evidence = "inferred"
seen.paired = [[1, 80]]
seen.dock = [[1, 3]]

[[reply]]
name = "color_space"
type = "ColorSpaceId"
meaning = "The window's color space."
evidence = "mac"
seen.paired = [[0xdf7d28d9, 80]]
seen.dock = [[0, 3]]

[[error]]
code = 1001
when = "`backing` is not a value that [BackingType] lists. This is checked before `shape`."
evidence = "binary"

[[error]]
code = 1000
when = "`shape` has no bytes, or is not a region. The 12-byte empty region is fine."
evidence = "binary"

[[fact]]
text = "In `paired`, flags, backing type and shape went together: 0x94 with type 2 and 1280×24, 0x20d with type 2 and 1×1, 0 with type 5 and an empty region. The recordings kept the bytes of 60 of the 80 shapes. Dock's three windows do not follow this: all have type 3 and 1280×800, with flags 0 or 0x1."
evidence = "mac"

[[fact]]
text = "All 40 windows made with flags 0x94 had an alpha channel. The 8 made with 0x20d had none, and their apps then asked for one."
evidence = "mac"

[[fact]]
text = "A later [ShapeWindow] sets the real frame of a window that starts out 1×1 or empty."
evidence = "mac"

[[fact]]
text = "The client looks at the first word of the state page before each drawing. If it has changed, the client asks for the pixels again."
evidence = "binary"

[[rule]]
id = "state-page"
who = "server"
level = "MUST"
text = "send a memory entry that the client can map, of at least 0x28 bytes"
why = "The client reads the page before each drawing."
evidence = "binary"

[[rule]]
id = "new-generation"
who = "server"
level = "SHOULD"
text = "change the first word of the state page when it replaces the window's pixels"
why = "Otherwise the client goes on drawing into the old ones."
evidence = "inferred"

[[rule]]
id = "same-constants"
who = "server"
level = "SHOULD"
text = "send 0x30007 and 1 in the two unknown words"
why = "Every sample has them. What a client does with other values is not known."
evidence = "mac"

[[rule]]
id = "empty-region"
who = "client"
level = "MUST"
text = "send an empty shape as the 12-byte empty region, not as no bytes"
why = "The server answers no bytes with 1000."
evidence = "binary"

[[unknown]]
text = "What the flags do."

[[unknown]]
text = "Whether the shape's coordinates are relative to the window or the desktop. Every shape started at (0, 0)."

[[unknown]]
text = "How the server picks the color space. Some windows in `goal27-mig-status-items` got 0 too."

[[unknown]]
text = "The other 36 bytes of the state page."
```

`definitions/routines/connections/ReenableUpdateForConnectionSync.toml`

```toml
id = 29238
port = "connection"
samples = { paired = 279 }
one_way = true
waits_on = "semaphore"
summary = "Lets the connection's window updates reach the screen again, after [DisableUpdateForConnection]."

[[request]]
name = "coalescing_port"
type = "port"
in = "port"
right = "MOVE_SEND"
meaning = "The port given to `SLSReenableUpdateTokenCoalescing`. The server coalesces the connection's visual updates on it."
evidence = "binary"
note = "Null in all 72 samples that were decoded."

[[request]]
name = "semaphore"
type = "semaphore"
in = "port"
right = "MOVE_SEND"
meaning = "Made by the client, which waits on it."
evidence = "binary"

[[request]]
name = "seed"
type = "UpdateSeed"
meaning = "The highest seed given to `SLSReenableUpdateTokenWithSeed` since the last call, or 0."
evidence = "binary"

[[fact]]
text = "There is no reply, but the call is synchronous. The client's thread, usually the main one, waits until the server signals the semaphore, for at most one second."
evidence = "binary"

[[fact]]
text = "If the call turns updates back on, Big Sur signals after session notification 0x130. Otherwise it signals at once."
evidence = "binary"

[[fact]]
text = "Notification 0x130 means that the update has reached the screen."
evidence = "inferred"

[[fact]]
text = "Apps sent it as often as [DisableUpdateForConnection]: 279 times each."
evidence = "mac"

[[rule]]
id = "signal-once"
who = "server"
level = "MUST"
text = "signal the semaphore exactly once for each request, within one second"
why = "Otherwise the app stops for one second, with no error and nothing in a log."
evidence = "run"

[[rule]]
id = "release-right"
who = "server"
level = "MUST"
text = "release the semaphore right after it signals"
why = "Otherwise the server keeps one more port right for every request."
evidence = "run"

[[rule]]
id = "null-semaphore"
who = "server"
level = "MUST"
text = "accept a semaphore that is null or dead, and skip the signal"
why = "Big Sur does. The client may have nothing to wait on."
evidence = "binary"

[[rule]]
id = "signal-after-update"
who = "server"
level = "SHOULD"
text = "signal only when the update is on screen, if the call turned updates back on"
why = "The app takes the signal to mean that its changes can be seen."
evidence = "inferred"

[[rule]]
id = "signal-at-exit"
who = "server"
level = "SHOULD"
text = "signal every semaphore it still holds before it shuts down"
why = "Otherwise each waiting app stops for up to one second."
evidence = "binary"

[[unknown]]
text = "What the seed is compared with, and what the server does with it."

[[unknown]]
text = "What Big Sur does with the semaphore when it refuses the request."
```

**Not in this test version**: strings and arrays inside a message, structures with fields of their own, and a type that depends on another field. The format needs a key such as `length_of`, a `kind = "struct"`, and the `by` rule from section 7. At least 36 of the 588 rows come after a part of variable length. Settle these before converting the pages that need them.

## 7. The types chapter

### How others define shared types

| Specification | How | Worth copying |
| --- | --- | --- |
| [X11, Common Types](https://www.x.org/releases/current/doc/xproto/x11protocol.html#Common_Types) | One table: `WINDOW` is a "32-bit value (top three bits guaranteed to be zero)". Numbers for enums are only in the [encoding appendix](https://www.x.org/releases/current/doc/xproto/x11protocol.html#Encoding::Common_Types), where unused bits are listed as "unused but must be zero". | Say what unused bits are. Don't split values from meanings: that makes two places to look. |
| [D-Bus](https://dbus.freedesktop.org/doc/dbus-specification.html#basic-types) | Base types with encoding and valid values. A boolean may be 0 or 1, and anything else is invalid. | One summary table. Always say what happens to other values. |
| [xcb XML](https://github.com/gitlab-freedesktop-mirrors/xcbproto/blob/master/src/xproto.xml) | `xidtype` for an id, `xidunion` for "a window or a pixmap". Enums mark each entry as a value or a bit. | The difference between `value` and `bit`. |
| [TLS, RFC 8446 §3](https://www.rfc-editor.org/rfc/rfc8446#section-3) | "Each definition is a different type." Unknown enum values are to be parsed and ignored unless the field says otherwise. A `select` chooses a type by the value of a field. | All of it, and `select` for `BindSurface`. |
| [Wayland](https://wayland.freedesktop.org/docs/html/ch04.html#creating-objects) | Object ids: who hands them out, in which range, and that 0 is null. | The best model for our ids. |
| [MS-RDPBCGR](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-rdpbcgr/00f1da4a-ee9c-421a-852f-c19f92343d73) | Flags in a table under the field that uses them. Basic types are in a [document of their own](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-dtyp/cca27429-5689-4a16-b2b4-9325d93e4ba2). | The table. Not the second document. |
| [Mach's `std_types.defs`](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/std_types.defs) | Names for plain integers and port rights. | The idea is native to this protocol. |

### What one definition holds

1. **Kind and wire form**: id, enum, flags, structure or bytes, and `u32` or `u64`. Size and alignment follow from that. Every field starts at a multiple of 4 bytes, also a 64-bit one. Say that once, at the top of the chapter.
2. **Apple's name**, and where it comes from.
3. **One sentence** on what it stands for.
4. **Values**: special ones for an id, all known ones for an enum or flags. And what happens with others.
5. **Life**, for ids: who hands it out, where it is valid, when it dies, what an old one gets, whether it is used again.
6. **Requirements** and **what is not known**.
7. **Used by**: generated.

### Is it a protocol fact or a choice of our code?

One question decides: **would a server written in C, by someone who never saw our code, have to agree with it?**

| Group | Examples | In the book? |
| --- | --- | --- |
| **Protocol** | `WindowId`, `ConnectionId`, `SurfaceId`, `SpaceId`, `DisplayId`, `ContextId`, `ColorSpaceId`, `StructuralRegionId`, `KeyFocusId`, `DisplayUuid`, `WindowLevel`, `WindowTags`, `OrderMode`, `BackingType`, `SpaceType`, `SpaceMask`, `EventType`, `EventMask`, `EventFlags`, `KeyFocusOptions`, `ReturnCode`, `UpdateSeed`, `Region`, property list | Yes |
| **How our programs talk to each other** | `Seq`, `BufferGeneration`, `FrameNumber`, `PortHandle`, `PortName`, `MemoryAccess` | No |
| **Linux and drawing** | `EvdevCode`, `XkbKeycode`, `MouseButtons`, `DisplayScale`, `RefreshRate`, `PixelMap` | No |
| **"We don't know", as a type** | `UnknownWord`, `Word`, `Unestablished` | No. In the book this is `unknown`, or a line under "Not known". |

A quick first test: is the type used in the message crates? `MouseButtons`, `DisplayScale` and `RefreshRate` are not. `PortKind` and `MemoryAccess` are, though, so the question above still decides.

### Where the shapes differ

**Rule: the book shows the wire. One field on the wire is one row, whatever Rust makes of it.** The differences go in the collapsed "In our code" part.

| On the wire | In our code | In the book |
| --- | --- | --- |
| `CreateWindow`: a memory descriptor and, further on, its byte count | One field, `shape` | Two rows, `shape` and `shape_size` |
| `BindSurface`: a kind and an id | One enum, `SurfaceContent`, with a variant for each kind | Two rows. The second says: by `kind`, 1 is a `WindowId`, 2 a `DisplayId`, 4 a `ContextId`. |
| `u64` tags | `WindowTags([u8; 16])`, 128 bits | 64 bits |
| `u32`, where the stub takes 2, 3 and 5 | `BackingType`: 0 is `Retained`, 2 is `Buffered`, the rest are `Other` | 2, 3 and 5, and status 1001 for others |
| A region whose origin we don't know | `Region<Unestablished>` | `Region`, and a line under "Not known" |
| `i32`: 1 is above, -1 is below | `GroupOrdering`, where every other number becomes `Above` | 1 and -1. Others: not known. |

`BackingType` is the best argument for this rule. Mirroring our Rust type would have put a value into the book that Big Sur refuses, and left out two that it takes.

### Whose names?

**Ours first, Apple's beside it with its source.** Reasons:

- Apple's name is known for only some of the types.
- Some known names come from people who guessed, and they can be wrong. The community header [CGSInternal](https://github.com/NUIKit/CGSInternal/blob/master/CGSWindow.h) lists the backing types as nonretained, retained, buffered. Apple's own `CGWindow.h` has retained as 0 and nonretained as 1.
- For window tags, the same header fits the low bits we decoded. It gives bit 44 the name "magic zoom" and 45 "super sticky", while Big Sur's server treats 44 as sticky.

So give every Apple name one of three sources: `public` (Apple's headers), `binary` (a symbol in Apple's binary) or `community` (somebody's reconstruction). Show both in the heading's first line, as in the definitions below.

**This needs a fifth evidence tag, `[public]`.** "0 is no window" is not from a recording or the binary. Apple's header says so. That is stronger than most of what we have.

### The three definitions as they appear in the book

Generated from the files in section 6. "Used by" lists only the three routines of the test version:

````markdown
## WindowId

id · `u32` · Apple's public name: `CGWindowID` (CGWindow.h)

Names a window. The number is good in the whole login session, not only on the connection that made the window. [public]

| Value | Name | Meaning | Evidence |
| ---: | --- | --- | --- |
| 0 | `NONE` | No window. Apple's name is `kCGNullWindowID`. | [public] |
| 3 | `MENU_BAR` | The menu bar, which the server owns. | [mac] |

- **Made by:** The server, in the reply to [CreateWindow](#createwindow).
- **Ends with:** [TerminateWindow](#terminatewindow).
- **After that:** An app that asked [GetWindowRightHolder](#getwindowrightholder) about a window it had just closed got status 1000, in all 8 samples. [mac]

- The server's own windows are 2, 3, 4 and 6. [GetWindowOwner](#getwindowowner) gives 0 as their owner. [mac]
- Clients asked for the owner of window 0xffffffff in 8 samples, and got status 1000 each time. [mac]

- A server **MUST NOT** give a window the id 0. Apple's public API uses 0 for no window. [public]
- A server **SHOULD NOT** give a new window the id of one that has just closed. Apps still ask about a window after they close it. With a reused id they would get the answer for another window. [mac]

Used by [CreateWindow](#createwindow), [SetWindowLevel](#setwindowlevel).

Not known:

- Whether Big Sur ever uses an id again. In two recordings the ids went up by one: 64 to 70, and 71 to 73.
- What happens to a window when its connection closes and the client never sent [TerminateWindow](#terminatewindow).

## WindowTags

flags · `u64` · a community header's name: `CGSWindowTagBit` (NUIKit/CGSInternal, CGSWindow.h)

Properties of a window that are on or off, one bit each. The low word comes first. [mac]

| Bit | Name | Meaning | Evidence |
| ---: | --- | --- | --- |
| 7 | `MOVES_WITH_PARENT` | The window has a parent in a movement group. The server sets the bit with the first parent and clears it with the last. | [binary] |
| 9 | `IGNORES_EVENTS` | The window takes no events. A press in it does not take the key focus away. | [binary] |
| 11 | `STICKY` | The window is in every Space, unless bit 42 is set too. | [binary] |
| 15 | `AVOIDS_ACTIVATION` (`SLSSetAvoidsActivation`) | Has a say in how a click activates the app. | [binary] |
| 16 | `PREVENTS_ACTIVATION` (`SLSSetPreventsActivation`) | Has a say in how a click activates the app. Set on every nonactivating panel. | [binary] |
| 19 | `DEFER_ORDERING` (`SLSSetDeferOrdering`) | Has a say in how a click activates the app. | [binary] |
| 20 | `DEFER_ACTIVATION` (`SLSSetDeferActivation`) | Has a say in how a click activates the app. | [binary] |
| 21 | `IGNORE_AS_FRONT_WINDOW` (`SLSSetIgnoreAsFrontWindow`) | Has a say in how a click activates the app. | [binary] |
| 36 |  | **Unknown.** [CopyWindowsWithOptionsAndTags](#copywindowswithoptionsandtags) lists such a window only with option 0x10. | [binary] |
| 42 |  | **Unknown.** Cancels bit 11. More rules for user Spaces apply, which are not read. | [binary] |
| 44 |  | **Unknown.** The window is in every Space, whatever bits 11 and 42 say. [CopyWindowsWithOptionsAndTags](#copywindowswithoptionsandtags) lists it only with options 0x2 and 0x200. | [binary] |
| 49 |  | **Unknown.** With option 0x80000000, [CopyWindowsWithOptionsAndTags](#copywindowswithoptionsandtags) lists such a window without checking its owner. | [binary] |

- **Made by:** Given in [CreateWindow](#createwindow), changed with [SetWindowListTags](#setwindowlisttags). Bit 7 is the server's.
- **Ends with:** The window.

- The community header's names fit bits 7, 9, 11, 15, 16, 19, 20 and 21. They do not fit 42 and 44, so its names for bits 32 and up are only hints. [inferred]

- A server **SHOULD** keep the bits it does not know, and return them in [GetWindowTags](#getwindowtags). A client could set a bit and read it back. No run has shown that one does. [inferred]

Used by [CreateWindow](#createwindow).

Not known:

- The other 52 bits. Dock sets 10, 12, 23, 41, 50 and 55 on windows it makes.

## BackingType

enum · `u32` · Apple's public name: `CGWindowBackingType` (CGWindow.h)

How a window's pixels are kept. [public]

| Value | Name | Meaning | Evidence |
| ---: | --- | --- | --- |
| 2 | `BUFFERED` (`kCGBackingStoreBuffered`) | Buffered. The only type that AppKit's header does not mark as deprecated. | [public] |
| 3 |  | **Unknown.** Taken by the server. No public name. Seen only on Dock's windows. | [binary] |
| 5 |  | **Unknown.** Taken by the server. No public name. In `paired` it always came with flags 0. | [binary] |
| other | | Status 1001. | [binary] |

- Apple's public header also names 0 (`kCGBackingStoreRetained`) and 1 (`kCGBackingStoreNonretained`). [CreateWindow](#createwindow) refuses both. [binary]

Used by [CreateWindow](#createwindow).

Not known:

- How 2, 3 and 5 differ. SkyLight's creation path treats 5 and 6 as cases of their own, but the server's stub refuses 6.
````

By a rough text search, 75 entries mention a window id, 21 a display id and 18 a connection id. So this is the change that readers will notice most.

## 8. Test vectors and conformance

RFC 9001 gives sample packets with intermediate values, so that an implementation "can be verified incrementally" ([Appendix A](https://www.rfc-editor.org/rfc/rfc9001#section-appendix.a)). MS-RDPBCGR annotates a dump [field by field](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-rdpbcgr/d8f1be0e-ca81-4caf-a494-3c161d21a7f2). Do both from one file.

**A vector is one complete message, plus what it decodes to, or the status it gets.** The collapsed example in an entry is then simply the first vector of that routine.

```toml
[[vector]]
name = "menu-bar-window"
from = "recorded"            # or "constructed"
recording = "goal27-mig-paired-3"
evidence = "mac"
request = """
00000080 4c000000 00000000 00000000 00000000 17730000
01000000
00000000 00000000 01010001 24000000
00000000 01000000
02000000 24000000 94000000 00000000 00000000 00000000
"""
memory = ["00000080 02000000 00000000 04000000 00000000 00050000 18000000 02000000 ffffff7f"]
fields = { backing = 2, shape_size = 36, flags = 0x94, tags = 0, unknown_72 = 0 }

[[vector]]
name = "backing-type-0"
from = "constructed"         # the menu-bar-window request with backing type 0
evidence = "binary"
request = """
00000080 4c000000 00000000 00000000 00000000 17730000
01000000
00000000 00000000 01010001 24000000
00000000 01000000
00000000 24000000 94000000 00000000 00000000 00000000
"""
memory = ["00000080 02000000 00000000 04000000 00000000 00050000 18000000 02000000 ffffff7f"]
status = 1001
```

I checked the first one: its bytes are in our `calculator-windows.txt` fixture, and its fields decode to these values.

- **Use the form our fixtures have.** Ports are 0, and the memory follows the message. Real port names and addresses mean nothing to anyone else.
- **Say where each comes from.** `recorded` is a fact about Big Sur. `constructed` is a message we made, with the answer read from the binary. Never mix them up.
- **Include errors.** `stub_errors.rs` already has such cases, taken from the stubs.
- **Bytes can't test behavior.** "Signal the semaphore within one second" needs a short script of steps. Give each requirement an anchor, and let such a test name it.

**Could someone test against the book alone?** For layouts, errors and replies with fixed content: yes. For drawing and input: no. Say so, and define levels:

| Level | What works | What we know |
| --- | --- | --- |
| Connects | The client gets a connection id | `GetSessionPort`, `GetCoreGraphicsServerVersion` and `NewConnectionPort` answered. A client got its id although `GetEventShmem`, `SetProcessNotifyInterests` and `GetDevices` were refused. `[run]` |
| Shows a window | A window is made and drawn | **Gap**: find the smallest set by refusing one routine at a time |
| Takes input | Clicks and keys arrive | **Gap** |

**Privacy.** Recordings can hold process ids, port numbers, bundle ids, window titles, file names, and display serial numbers and UUIDs. I listed all readable text of six or more characters in the three fixtures: 53 strings, all Apple's own names and keys. I did not check numbers or other text encodings. Rule: publish a vector only after a person has read its decoded fields, and replace anything that names a user, a file or a device.

The project never commits recordings, with the replay fixtures and a few recorded values as the owner's one exception. Vectors in the book's public repository need the same kind of exception.

## 9. Unknowns, versions and security

### Unknowns

Five different things are called "unknown" today. Tell them apart:

| Case | Write |
| --- | --- |
| A value we saw, meaning unknown | **Unknown.** And the value under "Seen" |
| Apple's code uses it, purpose unknown | **Unknown.** Goes to the window's layer backing. `[binary]` |
| Apple's code never reads it | **Ignored.** `[binary]` That is knowledge, and useful. |
| Bytes nobody sets | **Not set.** Don't compare them. |
| We never saw the call | "No samples", in the first line |

Put each unknown in its entry, as envytools does, and generate the "Known unknowns" page from them. Write what would settle it, if you know: "Record a window that does not start at (0, 0)".

### Versions

We know one build. Say so once, plainly:

> This book describes build 20G1443 (macOS Big Sur 11.7.11) and no other. "Big Sur" means this build. Nothing here says what another version does. We don't know of a way for a client and a server to agree on a version: `GetCoreGraphicsServerVersion` returns 600 in every sample, and we don't know what clients do with it.

- Don't add an empty "since" column. Add one when a second build is known. The Linux NTFS docs do this with an "OS" column ([example](https://flatcap.github.io/linux-ntfs/ntfs/attributes/standard_information.html)).
- A second build gets a second TSV. Comparing the two shows which layouts changed.
- Give the book a date and a short list of changes. PostgreSQL has one for its protocol ([§54.10](https://www.postgresql.org/docs/current/protocol-changes.html)).

### Security considerations

RFC 7322 makes this section mandatory in an RFC ([§4.8.5](https://www.rfc-editor.org/rfc/rfc7322#section-4.8.5)). RFC 3552 says what it must have: which attacks are out of scope and why, which are in scope, and which of those the protocol does and does not protect against ([§5](https://www.rfc-editor.org/rfc/rfc3552#section-5)).

Its usual attacker controls the network ([§3](https://www.rfc-editor.org/rfc/rfc3552#section-3)). Ours does not. **Our attacker is an app in the same login session that can send any bytes to its own connection port.** Say that first.

| Topic | What we can say now |
| --- | --- |
| Who is asking | Requests arrive on a port that belongs to one connection. Whoever can send to it acts as that client. |
| Other apps' windows | On Big Sur the universal owner, which is Dock, may change every window. `[binary]` Our server gives -304 for a window that the sender may not change. **Gap**: Big Sur's rule for everyone else. |
| Reading the screen | `GetWindowOwner` hides the sharing state from a caller that may not capture the screen. `[binary]` **Gap**: which other routines check. |
| Taking keys and events | Key focus, event capture and hot keys can take another app's input. **Gap**: who is allowed to. |
| Bad messages | Lengths, counts and regions come from the client. The size checks are in "Messages and errors". |
| Using up memory | A small property list can stand for a huge value. Our server stops at 4 MiB decoded. Its other limits are our choice, not Big Sur's. |
| Leaking memory | A `u8` is followed by three bytes that are not initialized. A server SHOULD send 0 there, so that it does not send old memory. |
| Leaking ports | A semaphore right that is never released is kept: one more for every request. `[run]` |

Two honest sentences to add. "We know only some of Big Sur's checks, so a missing check here does not mean that Big Sur has none." And: "A compatible server that leaves out a check may be less safe than Big Sur."

## 10. Checklists

### For each routine

- [ ] The first line has id, port, sizes, kind of call and samples.
- [ ] One sentence says what it does, not what its name says.
- [ ] Every field has a name or is marked unknown.
- [ ] Every field has a type from the types chapter, if one exists.
- [ ] "Seen" has values with counts, and names the recording if it is not `paired`.
- [ ] The evidence tag is for the meaning, not for the value.
- [ ] Errors are listed in the order they are checked.
- [ ] It says who releases each port right and each memory region.
- [ ] It says if the client waits for anything, and how long.
- [ ] Every requirement names a server or a client, says what breaks, and has evidence.
- [ ] No MUST rests on `[inferred]` or on `[mac]` alone.
- [ ] Big Sur is described in the present tense, without keywords.
- [ ] "Not known" lists what a reader would ask next.
- [ ] Our server appears only in its own note.
- [ ] The Rust docs say nothing that the entry lacks.
- [ ] The checks pass.

### For each type

- [ ] A C programmer would need it.
- [ ] It says what happens with a value that is not listed.
- [ ] For an id: who makes it, where it is valid, when it dies, what an old one gets.
- [ ] Apple's name has a source.
- [ ] Values that only our code has are left out.

### For each chapter

- [ ] The first paragraph says what question it answers, and for whom.
- [ ] It is clear if it is normative. The guide never is.
- [ ] Each fact has one home. Other places link to it.
- [ ] The normal path comes before the failures.
- [ ] Each term is explained at its first use or linked.
- [ ] Diagrams repeat the text and add no rules.
- [ ] Someone who has not read our code can follow it.

## 11. Mistakes I found in our pages and code

I changed none of them.

| Where | What |
| --- | --- |
| `CreateWindow`, tags | "0 in every sample" is true for `paired` only. Dock's three windows have 0x6000000011200, 0x80000000801400 and 0x80020000801000. |
| `CreateWindow`, backing type | Type 3 was recorded too: all three Dock windows have it, at 1280×800, with flags 0 or 0x1. So "flags, backing type and shape go together" is true for `paired` only. |
| `CreateWindow`, shape | The rule is given for all 80 samples. The recordings kept the shape's bytes in 60. |
| `CreateWindow`, missing | All 40 windows with flags 0x94 have an alpha channel and the 8 with 0x20d don't. Only a comment in `lifetime.rs` says so. Also missing: 1001 is checked before 1000. |
| `CreateWindow`, reply at 60 | "Unknown" on the page, "probably its resolution" in the Rust docs. |
| `ReenableUpdateForConnectionSync` | First port: "null in every sample" (279) on the page, 72 decoded samples in the Rust docs. |
| `DisableUpdateForConnection` | "Unknown" on the page, "probably a count" in the Rust docs. |
| `GetMenuBarUsesRTLLayoutOnDisplayLegacy` | The word at offset 32, before the string's length, has no row. |
| Error table in `wire-rules.md` | 1004 (`BindSurface`) and 1014 (`SetEventCapture`) are used in entries but not listed. |
| Our server and notifications | The note on `GetPortStreamOutofline` says it sends none. The one in `formats.md` says it sends 1310 and 1311. |
| `GetCoreGraphicsServerVersion` | "All 24 samples" in `evidence.md`, 51 samples in the reference. Probably one recording against four, but the text does not say so. |
| Connecting | The guide says the first call on the new port was nearly always `SetProcessNotifyInterests`. `formats.md` and `evidence.md` start with `SetConnectionNotifyInterests`. |
| Rust, `BackingType` | Names 0, which the stub refuses. Has no names for 3 and 5, which it takes. |
| Rust, `SpaceType` | Has no 1. The page says `SpaceCreate` takes it. |

## 12. Decisions for the user

1. **Is TOML with one file for each routine the format?** Section 6 shows five files to judge it by.
2. **Do we adopt the evidence table for keywords** (section 3)? It means few MUSTs at first.
3. **A fifth tag, `[public]`,** for Apple's public headers? It needs an emoji too.
4. **May recorded bytes go into the public book** as test vectors, and who reads them first?
5. **May the book quote community names** such as `CGSWindowTagBit`, marked as such?
6. **Requirements for clients too,** or only for servers? I would write both, servers first.
7. **Fix Rust's `BackingType` and `SpaceType` now,** or with the conversion?

### The order I would work in

| Step | Effort |
| --- | --- |
| 1. Conventions page and entry template | 5 minutes |
| 2. Fix the mistakes in section 11 | 10 minutes |
| 3. Tool, preprocessor, and `windows/attributes.md` as a trial. **Then the user looks at it.** | 20 minutes |
| 4. Types, about 45 | 20 minutes |
| 5. The other pages, one commit for each | 45 to 90 minutes |
| 6. Export, Rust tests, first vectors | 20 minutes |
| 7. Flows, lifetimes, security, versions | 30 minutes |
| 8. Generated `request!` calls, one crate on trial | 15 minutes |

These are estimates for an agent. None of it has been tried at full size. The user's review of the converted pages will probably take longer than the work itself. Closing the gaps in lifetimes, security and conformance needs new recordings, VM runs or work in the binary, and is not included.

## 13. What I could not check

- **Not opened**: Samba's notes on SMB3 (the server refused with 429), the MIG documentation of GNU Hurd (403), libimobiledevice's notes, and ASN.1. I used Apple's `mig` itself and the `.defs` files in xnu instead.
- **Partly read**: the Wayland Book (front page and contents only), "Implementing CIFS" (introduction only), and PostgreSQL's chapter on the protocol only.
- **GitHub mirrors** stand in for gitlab.freedesktop.org, which blocks scripts.
- **The definition tool is a test version.** It covers three routines. It has no strings, arrays or structures, and draws no byte strips. I built a two-page test book with it, not our book.
- **Fixtures, not recordings.** I checked values against the calls in `calculator-windows.txt` and `dock-startup.txt`. The counts for all of `paired` are the page's own.
- **Replies in Rust.** I compared the `request!` calls with the book, but not the `reply!` calls.
- **Counts from text search** (errors in 49 entries, window ids in 75) are approximate.

The test version was not kept. The real one was `tools/protospec.py` in `skylight-protocol`, until `skylight-idl` took its place (#225).
