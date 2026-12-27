# How to write the guide of "The SkyLight Protocol" as a story

Research report, December 26, 2026. No repository was changed.

How to read it:

- Section 1 is the short version. Sections 2 to 9 answer the eight questions in order. Section 10 lists decisions for the user, section 11 what I could not open or check.
- A claim about another work links to the page I read. **Judgment** marks my own opinion. "Share of story" figures are my estimates by eye.
- Facts about our protocol name the source file and section. `evidence.md` is `src/appendix/evidence.md` of the book. `checkpoints.md` is `docs/archive/checkpoints.md` of the main repository. Other file names are in `macos-internals/`.
- A line number such as L46 is a line of the pilot chapter in the book's worktree.

## 1. The short version

1. **The pilots are reference text with a scene on top.** The scene and the ending together are 9 to 13% of the words. In between, the order is by topic. The cause is our brief: it gave each chapter a list of topics, so it got a list of topics.
2. **Give the writer a story sheet, not a topic list.** For each chapter: what you try, what happens, what you wrongly believe, what the evidence says, what you change. Section 9 has the brief and one filled-in sheet.
3. **Tell the builder's story, with the app as the other character.** The app's own journey has no failures in it, because Apple's app and Apple's server always agree.
4. **Drop "The big picture" as a chapter.** Put a half-page map in the introduction. Each of its other parts appears in the chapter that needs it.
5. **Start with a real silence.** Without `launchservicesd`, Calculator sends WindowServer nothing at all. That is a better first scene than an app that has nobody to call, and it is in our sources.
6. **One main question per chapter, at most three or four new terms.** Everything else goes to the specification.
7. **Fourteen short chapters instead of ten.** The old chapter 8 was three stories in one. The window first shows its content at the end of chapter 6.
8. **Replace "why Apple did this" with "what breaks without it".** We have about ten real cases of that. It is honest and it teaches more.
9. **End every chapter with a note, "What really happened".** It says which parts we ran, in what order, what is a guess, and what is known only from Darling.
10. **Don't promise a build-along.** Readers can't get Apple's files or our setup from us. Give each chapter a checkpoint instead: what your server now does, and bytes to test it with.
11. **Write "The missing second" next, before the rest.** It is the best mystery we have. If the method works there, it works.

## 2. What makes these works good

### 2.1 Techniques

| Technique | Example | For us? |
| --- | --- | --- |
| **Show the wrong result first** | Crafting Interpreters opens a chapter with "Run this example now and it prints "global". It's supposed to print "outer"." ([Closures](https://craftinginterpreters.com/closures.html)) | Yes. Our best tool. |
| **Ask for a prediction before the result** | "Before you type this in and run it, decide what you think it *should* print." ([Resolving and Binding](https://craftinginterpreters.com/resolving-and-binding.html)) | Yes, once per chapter at most. |
| **Each answer leaves the next problem** | Git has stored a file, "But remembering the SHA-1 key for each version of your file isn't practical; plus, you aren't storing the filename". So it needs trees, then commits. ([Git Objects](https://git-scm.com/book/en/v2/Git-Internals-Git-Objects)) | Yes. This is how chapters should join. |
| **Fix it, then break it again** | A post fixes a kernel crash in its first part, then asks "So why do we need a whole post for this topic?" and shows a deeper one. ([Double Faults](https://os.phil-opp.com/double-fault-exceptions/)) | Yes, for chapters 6 and 8. |
| **A theory, a test, a dead end** | "That theory is out." A guess about a GPU timeout is tested and dropped before the real cause appears. ([The Impossible Bug](https://alyssarosenzweig.ca/blog/asahi-gpu-part-5.html)) | Yes, where we really had the wrong theory. |
| **Say what breaks without it** | "Disables the watchdog timer. Without this, the Mac will spontaneously reboot after a minute or so". ([Asahi, January and February 2021](https://asahilinux.org/2021/03/progress-report-january-february-2021/)) | Yes. It replaces motives. |
| **Every byte has a meaning** | Each group of bytes is shown with its explanation. ([TLS 1.3](https://tls13.xargs.org/)) | Yes, but only for messages the story needs. |
| **Leave a subject closed, and say so** | "...doesn't need to be understood in depth for the rest of this page." ([TLS 1.3](https://tls13.xargs.org/)) | Yes. |
| **A map that asks nothing of the reader** | "This isn't the chapter where you're expected to understand all of these pieces and parts." ([A Map of the Territory](https://craftinginterpreters.com/a-map-of-the-territory.html)) | Yes, but half a page and not 5,000 words. |
| **Show the goal first** | A Wayland tutorial shows the finished window before any code. ([Wayland from scratch](https://gaultier.github.io/blog/wayland_from_scratch.html)) | Yes, one real screenshot in the introduction. |
| **A check for people who use another language** | Implement DNS prints a correct query in hex, so any program can be compared with it. ([Part 1](https://implement-dns.wizardzines.com/book/part_1)) | Yes. Fits our recorded data. |
| **The reader types every line** | Kilo numbers its steps and says after each whether it compiles. ([Entering raw mode](https://viewsourcecode.org/snaptoken/kilo/02.enteringRawMode.html)) | No. See section 6. |
| **Jokes and a strong personal voice** | Beej, throughout. ([Guide to Network Programming](https://beej.us/guide/bgnet/html/)) | No. See 2.4. |
| **Reasons for the design** | TLS 1.3 must be "disguised" as 1.2 because of network boxes that reject what they don't know. ([TLS 1.3](https://tls13.xargs.org/)) | No. Those designers published their reasons. Apple didn't. |

### 2.2 The works, taken apart

**Crafting Interpreters**, [Resolving and Binding](https://craftinginterpreters.com/resolving-and-binding.html), about 6,500 words.

- *Opens* with a leak: a later feature has broken an earlier one. It then repeats the rules of scoping in a few paragraphs, and only then shows a program that prints the wrong thing.
- *Terms* come when the problem needs them.
- *Code* comes in small pieces. The author's tool runs a separate interpreter for each chapter, and checks it with the tests that should pass by then ([how the book was made](https://journal.stuffwithstuff.com/2020/04/05/crafting-crafting-interpreters/)).
- *Precise detail*: asides in the margin carry it. One aside says openly that its rule is less exact than a real specification.
- *Share of story*: about a quarter. The rest is explanation, but every part of it answers the opening.
- *Lesson*: a small story is enough if it asks a question that the whole chapter answers.

**The Illustrated TLS 1.3 Connection**, [one page](https://tls13.xargs.org/), about 15,700 words.

- *Opens* with the whole plot in one sentence: connect, send "ping", get "pong", end.
- *Problems*: almost none. Nothing goes wrong. It is a recording with notes, in order of time.
- *Bytes*: the best we have seen. Explanation, then bytes, record after record. Easy to spot test values. Commands that reproduce each step.
- *Ends* when the bytes end, with a link to the code and the captures.
- *Share of story*: near zero. It is order, not story.
- *Lesson*: copy how it shows bytes. Don't copy its structure. It also repeats a lot, because every record is complete in itself.

**The Wayland Book**, [Shared memory buffers](https://wayland-book.com/surfaces/shared-memory.html) and the chapters around it.

- *Opens* its design chapter with "Let's work our way from the bottom-up" ([whole text](https://wayland-book.com/print.html)). That is layer by layer, not problem by problem.
- *Terms* often come long before their use. An early chapter lists libdrm, libinput, Mesa and others. The [next section](https://wayland-book.com/introduction/goals.html) says "We are going to discuss these pieces very little".
- *Problem*: one very good one. After pages of buffers, "you may arrive at this point confused when your buffer is not shown on-screen". A surface needs a role first. It comes at the end of the section, as an aside.
- *First window*: chapter 7.3 ([example](https://wayland-book.com/xdg-shell-basics/example-code.html)).
- *Lesson*: that small moment is what our chapter 5 should be built on, because we have the same surprise: a window that exists and doesn't show.

**Writing an OS in Rust**, [Double Faults](https://os.phil-opp.com/double-fault-exceptions/) and [A Freestanding Rust Binary](https://os.phil-opp.com/freestanding-rust-binary/), about 4,200 and 4,500 words.

- *Opens* with a short summary. The first post lets a hurried reader jump to the result.
- *Problems*: a loop. Change something, build, show the real error, explain it, fix it. The double fault post provokes the crash on purpose and lists the causes as numbered steps.
- *Precise detail*: exact rules are quoted from the processor's manual.
- *Ends* with "What's next?".
- *Share of story*: about a third.
- *Lesson*: provoking a failure on purpose is a story in itself, and an honest one.

**Beej's Guide**, [sections 2 and 5](https://beej.us/guide/bgnet/html/), of about 39,700 words.

- *Opens* section 2 with "What?" and imagined questions from the reader. It has no problem to solve. The questions exist to be answered.
- *Order*: section 5 goes through the calls in the order you need them, because that is where "most people get stuck". A practical reason, stated plainly.
- *Precise detail*: a separate part with short manual pages.
- *Ends* its sections with what is still missing: the socket is "really no good by itself".
- *Lesson*: guide and reference in one book work if they stay apart. Imagined questions are a weak form of problem.

**Pro Git**, [Git Objects](https://git-scm.com/book/en/v2/Git-Internals-Git-Objects) and [References](https://git-scm.com/book/en/v2/Git-Internals-Git-References), about 3,400 and 1,800 words.

- *Opens* with the core idea and a command to try.
- *Problems*: a chain. Each object type leaves one thing unsolved, and the text names it: "the earlier problem remains".
- *Ends* by building an object by hand and letting Git read it. That proves the reader understood it.
- *A warning*: Julia Evans uses this very page as an example of leaving out a key idea ([Confusing explanations](https://jvns.ca/blog/confusing-explanations/)). A good chain of problems doesn't replace one clear sentence about the main point.

### 2.3 Stories of reverse engineering

These are closer to us than any of the six.

- **[How Samba was written](https://www.samba.org/ftp/tridge/misc/french_cafe.txt).** The author learns a protocol as you would learn French in a café: listen, provoke errors, then compare a "virtual waiter" with the real one. That is our method too: recordings, bad requests, and a comparison with Big Sur. He uses one analogy, sets its limits, and calls it "now rather stretched" himself.
- **[The Apple GPU and the Impossible Bug](https://alyssarosenzweig.ca/blog/asahi-gpu-part-5.html)**, about 2,300 words. The best single model for our chapters. It opens with the symptom in one line. It tests a theory and drops it. It explains how such GPUs work only when that explanation is the next clue. It has a fix "which does not fix the rendering!". It finds the purpose of a part by "Omitting each copy separately and seeing what breaks". It marks guesses with "suggests" and "it seems".
- **[Dissecting the M1 GPU, part II](https://alyssarosenzweig.ca/blog/asahi-gpu-part-2.html).** Gets something working, then says what it still doesn't explain: the reason "remains totally elusive". We need that sentence often.
- **[Tales of the M1 GPU](https://asahilinux.org/2022/11/tales-of-the-m1-gpu/).** Spends its first part on "What's a GPU?", then tells the work in order. Open about what is unknown: tables are there "for some reason?!".
- **[How Wine works 101](https://werat.dev/blog/how-wine-works-101/).** Tries to run a Windows program on Linux, gets the real error, and asks which steps are missing. It ends with a list of what it left out.
- **[Entirely Too Many Linked Lists](https://rust-unofficial.github.io/too-many-lists/first-layout.html).** Every idea arrives as a compiler error. The first version is called bad from the start, so nobody feels tricked. The joking is constant, and a matter of taste.

### 2.4 What research says about learning this way

| Finding | Source | What it means for us |
| --- | --- | --- |
| Stories are easier to understand and remember than essays, by a little over half a standard deviation. | [Mar and others, 2021](https://pmc.ncbi.nlm.nih.gov/articles/PMC8219577/), over 75 samples | Encouraging. But these are mostly general stories and essays, not technical guides. |
| With facts about the heart and blood, story and essay taught equally well overall. Readers who knew more learned more from the essay. | Wolfe and Mienko, 2007 ([abstract, from Crossref](https://api.crossref.org/works/10.1348/000709906X143902)), 90 students | The closest study to our case that I found, and it finds no overall gain. A reader who knows Mach will want to skip. |
| Trying a problem before the explanation beats the other order: 0.36 on average. For young children it was the reverse. | Sinha and Kapur, 2021 ([abstract, from Crossref](https://api.crossref.org/works/10.3102/00346543211019105)), 53 studies | The learner has to try. Reading about someone else's failure is not the same. So ask for a prediction. |
| The other order won in two experiments where many parts depend on each other. | Ashman and others, 2020. I only saw a search engine's summary. | Our messages have many such parts. Explain what a port is before asking anything about it. |
| Beginners learn more from worked examples than from solving problems. The gain goes away as they get better. | [Overview](https://en.wikipedia.org/wiki/Worked-example_effect) | Take the first message apart fully. Do less for later ones. |
| Interesting but irrelevant details harm learning. | [Report on a review of 58 studies](https://news.wsu.edu/press-release/2020/03/19/seductive-details-inhibit-learning/) | Our ban on weather and coffee is right. Odd facts that solve nothing are also out. |
| A conversational "you" helps memory and use of knowledge. In sessions over 35 minutes the effect was small and not significant. | [The authors' summary](https://www.teachermagazine.com/au_en/articles/engaging-students-through-a-conversational-writing-style) | Keep "you", but it won't carry a whole book. |

**Judgment.** The evidence supports problems before explanations and full examples early. It does not prove that a story frame teaches better. The frame earns its place by giving the order of the topics a reason, and by making people read on.

**Diátaxis** is a useful test, because our guide fits none of its boxes well.

- A [tutorial](https://diataxis.fr/tutorials/) is something the reader does. It should "Ruthlessly minimise explanation" and "Aspire to perfect reliability". We can offer neither.
- An [explanation](https://diataxis.fr/explanation/) is something the reader thinks about, and "a real or imagined *why* question" is a good start for one. That is what ours is: explanation, told in the order of discovery. So never write "do this now" as if the reader were at a keyboard.
- It also rejects "In this tutorial you will learn", as "presumptuous and a very poor pattern". All three pilots have a form of that sentence.

### 2.5 When stories fail

- **The reader needs one fact.** Parnas and Clements wrote in 1986 that readers of software documentation want "to understand the programs, not to relive their discovery" ([A Rational Design Process](https://userweb.cs.txstate.edu/~rp31/papers/Fake_it.pdf)). They also name the damage: text in the order things happen, where nobody can find anything again. *Our answer*: every fact in the guide is also in the specification, and each chapter ends with links to it. The same authors keep a record of rejected ideas and why. That record is what our guide is.
- **The prose is in the way.** One commenter calls tutorials "a bunch of prose I want to skip" before the steps, and then one step is missing ([discussion](https://news.ycombinator.com/item?id=45328247)). *Our answer*: headings that state the finding, so a reader can skim.
- **The false step isn't marked.** Showing the wrong way first can leave the reader "feeling misled". Evans suggests four honest forms: an experiment, a belief stated as a belief, a common mistake, or a mistake you made ([pattern 12](https://jvns.ca/blog/confusing-explanations/)). *Our answer*: section 7.
- **Too much at once, or too abstract.** Patterns 8 and 9 on the same page. Our first pilot has both.
- **"Look what I did."** Eevee describes tutorials that never say why, or what could go wrong ([Teaching tech](https://eev.ee/blog/2017/06/10/teaching-tech/)). The same essay asks for more narrative documentation between the primer and the reference.
- **It ages.** The first edition of the Rust OS blog carries a banner that it is [no longer updated](https://os.phil-opp.com/edition-1/). Crafting Interpreters left out build instructions because they "get out of date quickly" ([Introduction](https://craftinginterpreters.com/introduction.html)). Beej has a Solaris note he [could not test](https://beej.us/guide/bgnet/html/). We are lucky: Big Sur won't change. What will age is what our server does and doesn't answer. Keep that out of the guide.
- **A change runs through everything.** Diátaxis warns that changes to a tutorial "often cascade through the entire story" ([Tutorials](https://diataxis.fr/tutorials/)). A new finding about one message could break three chapters. *Our answer*: keep the story sheets. They show which chapter uses which fact.
- **It is never finished.** The Wayland Book still says chapters 11 onward "in large part remain to be written" ([Introduction](https://wayland-book.com/introduction.html)). Publish each chapter as a complete thing, and don't list empty ones.

## 3. Whose journey?

**Recommendation: the builder's. The app is the second character, and always the one that acts first.**

| | The builder | The app |
| --- | --- | --- |
| Where problems come from | Real ones: we had them | None. Apple's app and Apple's server agree, so each problem has to be a rhetorical question |
| What must be explained | What the server has to do | Why Apple built it so, which we don't know |
| Who the reader is | The same person | A spectator |
| Weakness | The builder sees only messages. Causes inside the app need a look into its code | Has the natural order of a launch |

The advice to follow the app works for TLS, because both sides are published and nothing needs to go wrong. We have the opposite: half the reasons are missing, and the failures are our best material.

The suggested opening has two more problems.

- **It asks a small question.** How does the app find the server? It looks up a name. That is one line, and no reader was wondering.
- **It is out of order.** An app with AppKit talks to `launchservicesd` before it touches WindowServer (`evidence.md`, "Calculator under Darling, up to its first window").

**The same opening, three ways.** The facts are from that section, and from `launch-services.md`, "Two daemons".

*The app's journey:*

> A user opens Calculator. Long before a button appears, the app has to introduce itself. It checks in with `launchservicesd`, the process that keeps track of running apps. Only then does it turn to WindowServer. It looks up the name `com.apple.windowserver.active` and sends a message of 24 bytes to the port it finds there. What does WindowServer do with it?

*The builder's journey:*

> You start Big Sur's Calculator on Linux and wait for it to call. Your listener is ready, under the name Apple's WindowServer uses. Nothing arrives. Calculator hasn't crashed. It is waiting inside a function called `_LSApplicationCheckIn`, and that has nothing to do with you. It wants `launchservicesd`, a process you don't have. You haven't written a line of your server yet, and the app is already stuck on somebody else's.

*Both, which I recommend:*

> You start Big Sur's Calculator on Linux and wait for it to call. Your listener is ready, under the name Apple's WindowServer uses. Nothing arrives.
>
> Calculator is busy with someone else. Before an app like this one talks to WindowServer, it checks in with a process called `launchservicesd`, and yours doesn't exist. So it waits in `_LSApplicationCheckIn`, and it will never get to you. If you want to hear a first message soon, you need a client that skips all that.

The third version keeps the builder's problem and tells what the app is doing and why it stops. It also gives a reason for the small test client, which today appears from nowhere in chapter 3.

**One thing is missing in all pilots: the place.** Where does "you" run Calculator? On a Mac, Apple's server already has the name you want to listen on. And the first failure only exists because a daemon is missing on Darling. Say "on Linux, with Darling" in the first chapter. Then half of the "known only from Darling" remarks turn into plain story.

## 4. The pilots, frankly

They are accurate, clear and dry. They would make a good overview of the specification. As a guide they fail in the same way three times: a scene, a list of goals, then all the facts sorted by topic, then a hook.

| Chapter | Words | Scene and ending | Routine and subsystem names |
| --- | --- | --- | --- |
| The big picture | 1,012 | 13% | 18 |
| Anatomy of a message | 1,475 | 9% | 2 |
| Connecting | 1,202 | 12% | 20 |

### Introduction

Mostly good. It says that the programmer is imagined and the failures are real. Keep that paragraph (L11).

- **L15 to L22**: the four tags. A guide reader doesn't meet them for a long time. Keep one sentence and link to the conventions page of the specification.
- **L5**: 660 routines, four recordings, screen size. True, but this is a stack of limits before any interest. Keep the version, "one virtual machine", and "most routines never appeared". The rest belongs in "How we know".
- **Add**: a picture of where the story ends, a half-page map, and one line for readers who already know Mach: which chapter to start at.

### The big picture

**It should not be a chapter.**

- **L3**: a scene in which nothing happens. It ends in two rhetorical questions. Our brief had to forbid saying what the app does, because we have no source for an app with no server. That was the sign that the scene was wrong.
- **L5**: the list of goals. Delete it.
- **L9**: good. Move it to the introduction's map. "Inside WindowServer, the server-side dispatch code also lives in SkyLight" is not needed.
- **L11**: helper processes that connect too. Nobody asked. Specification.
- **L13 to L17**: ports and send rights. The best part. Move it to the moment the first message arrives.
- **L21 to L27**: three ports before the reader has seen one. Each should appear when it is handed over. "Event taps", "window lists" and the Dock's connections are unexplained and unused.
- **L29 to L40**: the figure is good. It is the map.
- **L44 to L46**: a reference list written as a paragraph. Seven subsystems, their id ranges and counts. The same table is in the wire rules. Keep two facts, in chapter 2: a number picks the routine, and the reply's number is 100 higher.
- **L50 to L54**: twelve routine or format names in three paragraphs, on shared memory, backing and wakeups. Each one is the answer to a problem the reader will have six chapters later. Told here, it spoils the answer and can't be remembered.
- **L56**: a good hook. Keep it.

### Anatomy of a message

- **L3**: a real event at last. Good. "You are holding live bytes" is slightly too much.
- **L9 to L20**: fine, but the order is by offset. Lead with the two fields that matter now: which routine, and where to answer. The voucher can be "zero, ignore it".
- **L18**: the two port fields trade places on the way. A nice surprise, told flatly. It is a natural question for the reader: which of these two ports do I answer to?
- **L22 to L48**: the big detour. The first message is on the table and unanswered, and the text leaves for a window move that comes four chapters later. The bytes are right. They belong in the window chapter.
- **L50 to L54**: replies with a status and the 36-byte error. Needed only when you first refuse something, at the end of this chapter. `MIG_SERVER_DIED` isn't needed.
- **L60 to L64**: descriptors. **This is the real subject of the chapter.** The first answer must carry a port, and a port can't be sent as a number. The pilot reaches it after about 900 words, as one topic of many.
- **L68 and L69**: disposition numbers 17, 19 and 20. Specification. Memory descriptors come in the chapter where the first block of memory is needed.
- **L73 to L83**: sizes, counts and check order: "588", "72", "124", "28", "five of the 28". Pure reference. Only `MIG_BAD_ID` is needed.
- **L85**: gives away the surprise of the next chapter. Stop before "That turns out to be enough".

### Connecting

- **L3**: the best scene of the three, and all of it is spent in one paragraph. Three refusals, a success, a misleading recording and a hang, with three routine names that nobody has explained yet. This is the whole chapter. Tell it slowly.
- **L3** also changes the client without a word. Chapters 1 and 2 wait for Calculator. Now it is "a bare test client with no AppKit".
- **L5**: list of goals. Delete it.
- **L9**: `launchservicesd`, in brackets. A real failure, thrown away as a remark. It is now the opening of chapter 1.
- **L11**: "6 of 145 Big Sur samples". Specification.
- **L13**: good facts. The reply can be told as "you copy an answer you don't understand", which is what we did.
- **L15**: six long names in two sentences. Say "a burst of set-up calls" and link.
- **L17 to L34**: a good diagram. Put it after the story, as a summary.
- **L38**: string offsets and flag words. Specification.
- **L40**: how wakeups work. Chapter 7. Here it is enough that the client hands you a port and you put it away.
- **L42 to L44**: that the connection id is a port's name in Apple's server is a discovery. It is told as a fact. Show how it was found: the same number appears twice in one reply.
- **L46 to L50**: no-senders notifications. Good, and with a real trap. Give it its question: how do you know that a client has gone?
- **L52 to L56**: "What a client can do without". The result of the experiment comes two pages after the experiment.
- **L58 to L65**: the rules for a server. Useful, but they repeat the chapter. Keep at most three lines, each a link to the specification, where they are requirements.
- **L67**: a very good hook.

### Words that come too early

| Word | Now | When it is needed |
| --- | --- | --- |
| subsystem, MIG | chapter 1 | Chapter 2, for `MIG_BAD_ID`, in one sentence |
| session port, connection port | chapter 1 | When each is handed over: chapters 2 and 3 |
| memory entry, backing | chapter 1 | Chapters 4 and 9 |
| wakeup, event stream | chapters 1 and 3 | Chapter 7 |
| NDR record | chapter 2, in a detour | Chapter 2, when you write your first refusal |
| voucher, disposition | chapter 2 | Not in the guide |

## 5. The chapter plan

What changed from the old plan:

- "The big picture" is gone. Old chapter 2 becomes 1 and 2.
- Display state moves out of old chapter 8. It is the first thing that goes wrong after connecting.
- Old chapter 6 becomes two. The one-second stall deserves its own.
- The menu bar moves before "two apps", because the failure with two apps is a menu that won't open.
- Old chapter 8 becomes three.

| # | Chapter | What drives it | How strong |
| --- | --- | --- | --- |
| 1 | The app that says nothing | No message at all | Strong |
| 2 | Twenty-four bytes | You must answer with a port | Weak: no real failure |
| 3 | Say no, but say something | Refusals work, silence hangs | Strong |
| 4 | Asked sixteen times | An empty reply means "keep your copy" | Strong |
| 5 | A window nobody can see | Created, and not on screen | Medium: seen on macOS |
| 6 | A request that should not have come | One refusal kills the connection | Strong |
| 7 | A knock with no message | An empty wakeup | Medium |
| 8 | The missing second | Correct, but one or two seconds late | Strongest |
| 9 | The bar that wasn't there | Refusals that cost something after all | Medium |
| 10 | The é nobody sent | Typing doesn't use your text | Medium: seen on macOS |
| 11 | Two apps | The menu that stays shut | Strong |
| 12 | The menu that closed itself | A page of zeros | Strong |
| 13 | The Dock gives up | A missing Space aborts an app | Strong |
| 14 | What you have built | None | Ending |

**When does the reader see something?** A result in text in chapter 3: the connection number. A figure in chapter 5: an empty rectangle at Calculator's real place and size, labeled as a drawing. Calculator itself in chapter 6. Diátaxis wants "visible results early and often" ([Tutorials](https://diataxis.fr/tutorials/)), so the goal picture goes in the introduction. I tried to move the window ahead of the display state, to get there sooner. The sources don't support it: when the first pixels appeared, the server was already answering with a recorded display state (`checkpoints.md`, "Calculator on Apple's SkyLight", step 3).

### The chapters

**1. The app that says nothing**
- *Problem*: you listen under WindowServer's name, and Calculator never calls.
- *Real failure*: without `launchservicesd` it waits in `_LSApplicationCheckIn` and sends nothing. Known from Darling. (`evidence.md`, "Calculator under Darling, up to its first window")
- *Turn*: use a tiny client with no AppKit that only calls `SLSMainConnectionID`. ("Under Darling, against our server")
- *Earns*: SkyLight, port, receive right and send right, the service name.
- *Works at the end*: a message arrives.
- *Hook*: it has 24 bytes and no content. It still wants an answer.
- *Note*: in reality the small client ran first and Calculator later. Say so.

**2. Twenty-four bytes**
- *Problem*: read the message and answer it.
- *Surprise*: the answer is a port, and a port can't be written as a number. (`handshake.md`, "GetSessionPort"; `wire-rules.md`, "Message layout")
- **Gap**: our sources have no real failure here. Don't invent one. Let the reader's question drive it: which of the two ports do I answer to? What is a port's number worth in another process?
- *Earns*: header, message id, reply port, port descriptor. At the end `MIG_BAD_ID` and the 36-byte refusal.
- *Works*: the client accepts the port and uses it.
- *Hook*: more messages come, and you know none of them.

**3. Say no, but say something**
- *Problem*: how much do you have to understand?
- *Real failure*: three refusals do no harm, one silence stops the client forever. The recording had a hole that looked like silence. (`evidence.md`, "Under Darling, against our server" and "Calculator under Darling"; `processes.md`, "SetProcessNotifyInterests")
- *Earns*: connection port, connection id, one-way request, no-senders notification with its trap.
- *Works*: the client has a connection. `SLSConnectionGetPID` returns its own process id.
- *Hook*: now `launchservicesd` is there and you start Calculator. It runs all the way to `CreateWindow`, but it keeps asking you the same thing.

**4. Asked sixteen times**
- *Problem*: one question comes sixteen times in one run.
- *Real failure*: an empty reply means "your copy is current". The app has no copy. (`evidence.md`, same section; `displays.md`, "GetDisplaySystemState")
- *Earns*: seed, cache, memory sent out of line. Shared pages in one paragraph: you left them all zero and nothing complained. Chapter 12 collects that debt.
- *Works*: one full reply, then 45 short ones. ("Layer contexts without a render server")
- *Hook*: Calculator makes its window.

**5. A window nobody can see**
- *Problem*: the window exists in your list. What does it take to be seen?
- *Real surprise*: AppKit often makes it at 1×1 and shapes it later. A window that was drawn but never ordered in stayed off screen. (`skylight-windows.md`, "Windows"; `events-and-menus.md`, "Ordering on real macOS"; `attributes.md`, "CreateWindow")
- *Earns*: window id, shape in window coordinates, position on the desktop, ordering. Levels in one sentence.
- *Bytes*: the real window move of the pilot, id `29207`. Its fourth argument is the display seed, 4, which the reader knows from chapter 4.
- *Works*: you know that Calculator is at (171, 51) and 232×321 in size. The recording has (171, 157). Say which run each number comes from.
- *Hook*: you know where it is, and it is empty.

**6. A request that should not have come**
- *Problem*: what is in the window?
- *Real failure*: you refuse `CreateLayerContext` as you refused others. Calculator drops its connection 0.2 seconds later. (`evidence.md`, "Layer contexts without a render server")
- *Second turn*: the request is in none of the four recordings. On a Mac the app finds a different server, `com.apple.CARenderServer`, and never asks this one.
- *Earns*: layer context, render server.
- *Honest limit*: the way out leaves the protocol. Sugarplum takes the call over inside the app and draws the layers there. Say that plainly, and say that the other way, a render server, is not done.
- *Works*: **Calculator is on the screen.** ("Step 3" in `checkpoints.md`)
- *Hook*: click a button. Nothing happens, because you have never told the app about a click.

**7. A knock with no message**
- *Problem*: how do you tell an app about a click?
- *Real surprise*: the server sends 24 bytes with id 0 and nothing in them. The app then comes and fetches. (`evidence.md`, "What the client needs" and "Events: the wakeup and the stream")
- *Earns*: event port (from chapter 3), wakeup, event stream.
- *Detail worth telling*: a little-endian stream has big-endian floats in it.
- *Works*: `2 + 3 =` shows `5`, with 13 wakeups and 26 fetches. (`checkpoints.md`, "Events, increment 1")
- *Hook*: some clicks take one or two seconds.

**8. The missing second**
- *Problem*: everything is right, but late. Nothing fails and nothing is logged.
- *Clue*: about 1.1 or 2.1 seconds. That looks like a timeout.
- *Wrong theory*: the screen's refresh timing. (`checkpoints.md`, "One-second stalls". It says only that this was not the cause. Ask whoever did the work how seriously it was suspected.)
- *Cause*: a one-way message carries a semaphore, and the app's thread waits for it, one second at most. (`evidence.md`, "Re-enabling updates makes the app wait")
- *Earns*: semaphore right, "one-way" doesn't mean "nobody waits", holding back updates.
- *Works*: the app goes on within 1.2 ms. The slowest press falls from 2109 to 568 ms.
- *Hook*: Calculator is fast now, and it still has no menu bar.

**9. The bar that wasn't there**
- *Problem*: the menu bar is missing. The app never complained, because a failed backing request isn't fatal. (`evidence.md`, "Window backing")
- *Surprise*: given memory, Calculator draws six strips of 1280×24. `SetMenuBars` names only two of them, and none is ever on screen. The bar you see on a Mac is a window of WindowServer's own, number 3. (`events-and-menus.md`, "Menu bar tracking on real macOS")
- *Earns*: backing memory, generation word, image window.
- *Works*: the bar is there next to the `5`.
- *Hook*: File, Edit, View. Now type something.

**10. The é nobody sent**
- *Problem*: what does a key event have to say?
- *Real surprise*: on a Mac, Option-E and then E typed `é`, although the event for E carried no text. The app works it out itself. (`events-and-menus.md`, "Event fields on delivery")
- **Gap**: no failure of our server. The nearest is that every app had a US layout on Darling, whatever the settings said. That came from refused sandbox checks, not from the protocol. (`app-startup.md`, "Sandbox and preferences")
- *Earns*: key code and character, keyboard layout, dead key. Short: 600 to 800 words.
- *Works*: `4 + 5 =` shows `9`.
- *Hook*: keys go to the active app. Start a second one, and which is that?

**11. Two apps**
- *Problem*: with TextEdit beside it, Calculator's View menu stays shut.
- *Cause*: HIToolbox, the framework that tracks menus, opens them only in the app LaunchServices thinks is in front. Your server never told it. With a single app nobody noticed. (`launch-services.md`, "Becoming frontmost"; `events-and-menus.md`, "HIToolbox's own menu bar tracking")
- *Earns*: front process, activation, window levels.
- *Works*: switching apps, menus in both.
- *Honest note*: in that run TextEdit used our own older SkyLight.
- *Hook*: the menus on the right side of the bar belong to other processes.

**12. The menu that closed itself**
- *Problem*: the Eject menu opens and closes 28 ms later. App menus are fine.
- *Cause*: the menu compares the release with the point where tracking began, and reads that point from a shared page. You left it zero, so tracking began at (0, 0). (`events-and-menus.md`, "Whether a click leaves a menu open")
- *Earns*: the scoreboard page, status items.
- *Works*: status menus stay open. Pays back chapter 4.
- *Hook*: one part of the screen is still missing.

**13. The Dock gives up**
- *Problem*: the Dock aborts at launch.
- *Cause*: it asks for the Spaces of each display and gets nothing. It needs one display with one user Space. (`finder-and-dock.md`, "Dock")
- *Second turn*: its app switcher never shows if only a window's owner may change it. The Dock is the universal owner. This half is known from macOS, not from a failure of ours.
- *Earns*: Space, managed display, universal owner.
- *Works*: a desktop with a Dock.

**14. What you have built**
- No scene. Go back to the map of the introduction and name what each part does now.
- Say what you still refuse, what you still copy without understanding, and that most of the 660 routines never appeared. (`unknowns.md`)
- End with where to go in the specification.

## 6. The shape of a chapter

### The pattern

1. **Scene**, 60 to 120 words. What you just did, what came back. No goals list.
2. **The question**, in one sentence. The chapter answers it.
3. **Two or three rounds** of: try, result, what it means, the one idea you need. The idea gets its name *after* the reader has seen the thing.
4. **The main point in one plain sentence.** Set apart, so that a skimming reader finds it.
5. **What works now**, two sentences. **What doesn't**, one or two. That is the hook.
6. **Three small parts at the end**, always the same: *Checkpoint*, *What really happened*, *In the specification*.

### Rules

| Subject | Rule |
| --- | --- |
| **Length** | 900 to 1,400 words, without the end parts. Chapter 10 less. All fourteen are then about as long as the TLS page. |
| **Story and explanation** | A third story, two thirds explanation, mixed. No more than about 200 words of explanation without returning to the experiment. |
| **Voice** | "You" did it, now. "We" is the authors, and only for how we know something. |
| **Terms** | At most four new ones. Bold and explained in one sentence where needed. Never in a heading before that. |
| **Routine names** | About six in a chapter, each with a link the first time. If a name isn't used again in the chapter, describe it: "a burst of set-up calls". |
| **Numbers** | Only those the reader uses, compares or is surprised by. "Sixteen times", yes. "588 of 660", no. No sample counts. |
| **Bytes** | Only bytes the reader has to decode now, 48 at most, real and exported by a tool. Take the first message fully apart. Later show only the new part. |
| **Code** | At most two pieces of up to 12 lines, checked against our server. The Rust-like names should be those of the types chapter. |
| **Diagrams** | One, where order or ownership matters. Only things already named. Reuse the map of the introduction with the newly reached part marked. |
| **Predictions** | One per chapter, just before the surprise, as a quoted line. The answer follows at once. No quiz. |
| **Headings** | State the finding: "A refusal is an answer", not "Error handling". |
| **Links** | First mention of a routine, and the list at the end. No sentence should need the link to be understood. |
| **Requirements** | No MUST or SHOULD in capitals. That language is for the specification. |
| **Our server** | Not in the story, only in "What really happened". It changes, macOS 11 doesn't. |

### Should the reader write code?

**No full build-along.** (Judgment.)

- To run it, a reader needs Apple's files, Darling and a relay for Mach messages. We can't give them the first.
- The good build-alongs prove that every step works. Crafting Interpreters has a tool that builds and tests each chapter's program ([how](https://journal.stuffwithstuff.com/2020/04/05/crafting-crafting-interpreters/)). We would need the same, plus a virtual machine.
- A build-along that fails for the reader is worse than none.

**Do this instead.** A *Checkpoint* at the end of each chapter:

- a small table of what your server does now, by message: answers, refuses, copies, ignores;
- where it helps, one recorded request and the values a correct decoder finds in it, as [Implement DNS](https://implement-dns.wizardzines.com/book/part_1) does with a hex query. This works in any language and needs no Mac. The specification research plans test vectors too; use the same files.

## 7. Telling it honestly

**1. Three kinds of sentence, and the reader can always tell which one it is.**

| Kind | Example | Rule |
| --- | --- | --- |
| Imagined | "You expect that to be the end." | Free, but only thoughts, choices and the act of trying. |
| Real | "Calculator drops its connection." | Must be in the sources. |
| Reading | "The 600 is probably the version." | Says "probably", "by its name", or "nobody knows yet". |

**2. A wrong step is an experiment, or a stated belief.** "Try leaving it unanswered" or "It looks one-way". Never explain the wrong thing as if it were right and take it back later. Correct it within the same section.

**3. A wrong belief must have been possible.** The recording really has no reply for that message, so the belief is fair. Don't invent a silly one.

**4. "What really happened" at the end of every chapter.** Three to five lines: what was run and where, in which order it really went, what is a guess, what is known only from Darling. Example for chapter 3 in section 8.

**5. Rearranging is fine if we say so.** Parnas and Clements defend documents that show a cleaner path than the real one, and compare it with how mathematicians publish proofs ([paper](https://userweb.cs.txstate.edu/~rp31/papers/Fake_it.pdf)). But never move a failure to a place where it could not have happened. The first pixels before the display state would be such a case.

**6. Darling is the workbench, not a footnote.** The story takes place there. So say "on a Mac" when something was seen on macOS, and mark a Darling problem as one: "This isn't the protocol's fault. A Mac has this process."

**7. No motives.** Instead of "Apple uses a semaphore so that...", write one of these:

- what it does: "The app waits until you signal it, or for one second."
- what breaks: "Leave it out, and every change costs a second."
- what it allows: "One fetch can bring several events." Only if the sources show it.
- nothing: "We don't know why it is there."

Forbidden words, unless a source has them: *so that*, *in order to*, *designed to*, *Apple wanted*, *to avoid*, *for performance*, when the subject is Apple or macOS.

**8. The programmer may use only tools we used**: recordings, reading the binary, runs on Darling. If the cause was found in the binary, say so: "The answer is in the app's own code." A server that sees only messages could never find the semaphore's one-second limit.

## 8. A rewritten opening for chapter 3

About 480 words. Links are written for `src/guide/`.

---

# Say no, but say something

Your test client makes one call. It asks SkyLight for a connection with `SLSMainConnectionID` and waits for the number that comes back. You answered its first message with a port. Now a second message has arrived on that port.

It is 24 bytes long again, so it is nothing but a header. The id is `29000`, `GetCoreGraphicsServerVersion`. The name asks for a version. You have no idea what a good answer looks like, so you copy one. In the recording, Apple's server gave the same answer every time: the session port once more, then `600`, `0` and a single byte `1`. The 600 is probably the version. Nobody has worked out the other two.

The client takes it and sends `GetEventShmem`. By its name, it wants shared memory for events. Copying won't help here. The reply has to hand over the memory itself, and you don't know what belongs in it. So you refuse, the way you learned in the last chapter: 36 bytes, with `MIG_BAD_ID` where the status goes.

You expect that to be the end. It isn't. The client goes straight on to `NewConnectionPort`, the request you have been waiting for. You make a port for this one client. You reply with a right to it, and with a number for the new connection. You pick `65538`.

Two more messages arrive, on the new port this time: `SetProcessNotifyInterests` and `GetDevices`. You know neither, so you refuse both. And then `SLSMainConnectionID` returns `65538`.

Six messages. You answered three and refused three, and the client got what it came for.

So how much of an answer does it need? Look up `SetProcessNotifyInterests` in the recording. The request is there again and again. A reply never is. Some requests in this protocol don't want one, and this looks like one of them. Try it. Run the client again, change nothing else, and leave that one message unanswered.

> **Before you read on:** does the client get its connection?

It doesn't. `SLSMainConnectionID` never returns. The client gives no error. It waits for your reply, and it will wait forever.

The recording had misled you. Apple's server does answer this message. The tool that made the recording misses the reply of this one routine, so a hole in the evidence looked like silence. The message itself told the truth. A request that wants a reply names a port to send it to, and this one does.

**If a message names a reply port, send something there.** A refusal is an answer, and it is often enough. Silence can stop the app for good.

You now have a client with a connection, and you understood almost nothing it said. That leaves three questions. What was in `NewConnectionPort`, the one request that mattered? What does the number `65538` stand for? And how will you know when this client is gone?

---

**The facts and their sources**

| In the text | Source |
| --- | --- |
| Six messages, their order, their ports; three refused; a connection id came back | `evidence.md`, "Under Darling, against our server" [run] |
| 24-byte request; reply with the session port, 600, 0, 1, the same every time | `handshake.md`, "GetCoreGraphicsServerVersion" [mac]; the version is [inferred] |
| `GetEventShmem` replies with port rights to memory | `receiving.md`, "GetEventShmem" [binary] |
| 36-byte error reply; `MIG_BAD_ID` | `wire-rules.md`, "Replies and errors" |
| 65538 | `evidence.md`, same section [run]; it was our server's first id |
| No reply in the recording, and why; the endless wait | `processes.md`, "SetProcessNotifyInterests" [run]; `evidence.md`, "Calculator under Darling" |
| A request that wants a reply has a reply port | `wire-rules.md`, "Replies and errors" [mac] |

Two things to check. That the unanswered call was this client's, and that nobody signals an error, are my reading of "a client that gets no reply waits forever". And the text says "you pick 65538", but it was simply the first id our server gave out.

**"What really happened" for this chapter**

> The six messages, their order and the three refusals come from one run of Apple's SkyLight on Darling, against Sugarplum's server and the small relay that holds its Mach ports. The endless wait was seen on Darling too, but we don't claim that it was found by this experiment. The recording is from a Mac. What the `0` and the `1` mean, nobody knows. Calculator, run later, began with the same calls.

## 9. The brief and the checklist

### 9.1 How the work should run

1. **We write a story sheet for each chapter** (template below). It takes the facts, the order and the experiments. This is where the real work is, and it should not be left to the writing model.
2. **Gemini writes from the brief and the sheets.** Two or three chapters at a time, no more. It returns the text and a list of every sentence it imagined.
3. **An Opus agent checks the facts** with the first half of the checklist and corrects them.
4. **Then it reads once more as the reader**, with the second half. Facts first, because corrections often damage the story. The pilots show it: many careful half-sentences were added until the story was gone.
5. **When a correction needs more than one extra clause**, move the detail to the specification or to "What really happened". Don't put it in the sentence.

### 9.2 The brief, ready to use

Copy from here to the end of 9.3. Replace what is in angle brackets.

````markdown
# Brief: chapters of the guide in "The SkyLight Protocol"

Write these Markdown files into `chapters/guide/`: <file names>. Change nothing else, and do not use the web.

## The book

Mac apps show windows and get input by sending Mach messages to a process called WindowServer. The code in the app that does this is Apple's private framework SkyLight. Apple does not document these messages. This book does, for macOS Big Sur 11.7.11 (build 20G1443, Intel).

The book has two parts. The specification says exactly what each message contains. The guide, which you are writing, is for understanding. It tells how someone works out the protocol by building a server for it.

**The reader** is a programmer who has never used Mach and may want to build a compatible server or client. They know processes, sockets, shared memory and hexadecimal. They are reading, not typing. Never write as if they were running your commands.

## The story

"You" are a programmer who writes a WindowServer from scratch. You work on Linux, with Darling, a layer that runs Mac programs there. You have Big Sur's Calculator, with Apple's SkyLight inside it. You also have a recording of a real WindowServer on a Mac, and you can read Apple's binary.

The app is the other character. It always moves first: it asks, waits, goes on or gives up. You find out why.

Every chapter has a **story sheet** in `sheets/`. It lists the beats in order. Follow it. If a beat doesn't work, say so in your reply. Don't invent a different one.

## How a chapter goes

1. **Scene**, 60 to 120 words: what you just did and what came back.
2. **The question** the chapter answers, in one sentence.
3. **Two or three rounds**: you try something, something happens, you work out what it means, you need one new idea. Show the thing first and name it after.
4. **The main point**, one or two plain sentences, in bold.
5. **What works now**, then what doesn't. Stop there. Don't tell what the next chapter finds.
6. Three short parts, always with these headings:
   - `## Checkpoint`: a table of what your server does now with each message: answers, copies, ignores or refuses.
   - `## What really happened`: 3 to 5 lines from the sheet. What was run and where, what order it really went in, what is a guess, what is known only from Darling.
   - `## In the specification`: links to the entries behind this chapter.

Never write a list of goals ("By the end of this chapter, you will..."). Never sort a chapter by topic. If you are writing a list of facts, stop: it belongs in the specification.

## Limits

- 900 to 1,400 words, without the three parts at the end.
- About a third of the text is story. Never more than 200 words of explanation without coming back to the experiment.
- At most four new terms, and only those on the sheet. Each is bold and explained in one sentence, at the place where it is needed.
- About six routine names. Link the first mention. If you would use a name only once, describe it instead ("a burst of set-up calls").
- Only numbers that the reader uses, compares or is surprised by. No sample counts.
- Bytes only if they are on the sheet, copied exactly.
- At most two pieces of code, 12 lines each, only if they are on the sheet.
- At most one Mermaid diagram. Only things that already have a name.
- One question to the reader before the main surprise, on a line of its own, as a quote that starts with **Before you read on:**. Answer it in the next sentence.

## What is true and what is imagined

Facts matter more than style. Every sentence will be checked.

1. **Imagined**: only what you think, expect, choose and try.
2. **Real**: everything the app, the messages, Mach and macOS do. It must be on the sheet or in `sources/`. Never invent an error text, log line, byte, timing, function or tool.
3. **Uncertain**: say it in words: "probably", "by its name", "nobody knows yet". Never let a guess become a fact two paragraphs later.
4. **A wrong step is an experiment or a stated belief**: "Try leaving it unanswered", "It looks one-way". Correct it in the same section. Never explain something wrong as if it were right.
5. **Never say why Apple built something.** Don't use "so that", "in order to", "designed to" or "to avoid" about Apple or macOS. Say what it does, what breaks without it, or that we don't know.
6. **Keep the places apart.** The story happens on Linux with Darling. Say "on a Mac" when something was seen there. If a problem is Darling's and not the protocol's, say so.
7. **Don't mention Sugarplum's server** outside "What really happened".
8. General facts about Mach may come from your own knowledge. Keep them basic and list them in your reply.
9. If a fact is missing, leave it out and list it in your reply.

The tags in `sources/` mean: [mac] seen on a Mac, [binary] read in Apple's program, [run] seen on Darling, [inferred] a guess. Don't print them.

## Style

- Warm, direct, concrete. Short sentences, plain words, active voice, present tense.
- "You" is the reader in the story. "We" is the authors, only to say how something is known.
- Headings say what was found: "A refusal is an answer", not "Error handling".
- No names, weather, late nights, coffee, jokes or drama. The puzzle is the interest.
- No hype, no "Let's dive in", no emoji, no em dashes. Never two questions in a row, except a short list of what is still open.
- An analogy only if it is accurate. Drop it when it stops helping.
- Never use MUST, SHOULD or MAY in capitals.
- Routine names, types and hex in backticks.

## Format

- One `#` title, then `##` headings. No front matter.
- Links are relative to the chapter, for example `../reference/connections/handshake.md#newconnectionport`. Link only to headings that exist in `sources/`.

## An example of the tone

<Paste the opening from section 8 of the research report, without its tables.>

## Your reply

1. The files you wrote, with word counts without the end parts.
2. Every sentence that says something you *think, expect or try* and is not on the sheet.
3. Every general fact about Mach that came from your own knowledge.
4. What you left out for lack of a source, and every beat that didn't work.
````

### 9.3 The story sheet

**Template**

````markdown
# Sheet: <number>. <title>

- **Where we are:** what works, from the last chapter.
- **Question:** one sentence.
- **Main point:** one sentence.
- **New terms (at most 4):**
- **Known from before:** terms the writer may use without explaining.
- **Not here:** what belongs in the specification or in another chapter.

| Beat | What you try or see | What happens (real) | Source and tag |
| --- | --- | --- | --- |

- **Wrong belief, and why it is fair:**
- **Question to the reader, and its answer:**
- **Bytes or code, exact:**
- **What works now:**
- **Hook:** a real symptom, without its cause.
- **What really happened:** real order, runs, guesses, Darling only.
- **Gaps:** what no source says.
````

**Filled in, for chapter 3**

````markdown
# Sheet: 3. Say no, but say something

- **Where we are:** the test client's first message got a port back.
- **Question:** how much of what a client says do you have to understand?
- **Main point:** if a message names a reply port, send something there. A refusal is an answer. Silence can stop the app for good.
- **New terms:** connection port, connection id, one-way request, no-senders notification.
- **Known from before:** port, send right, receive right, message id, reply port, port descriptor, `MIG_BAD_ID`, the 36-byte refusal.
- **Not here:** flag words, sizes, sample counts, the list of set-up calls, how wakeups work, 6 failed samples of 145.

| Beat | What you try or see | What happens (real) | Source and tag |
| --- | --- | --- | --- |
| 1 | `GetCoreGraphicsServerVersion` comes. You copy Apple's answer | session port, 600, 0, 1. The client goes on | handshake.md [mac]; evidence.md, "Under Darling, against our server" [run] |
| 2 | `GetEventShmem` comes. You refuse | The client goes on | evidence.md, same [run] |
| 3 | `NewConnectionPort` comes. You give a port and an id | It uses both | evidence.md, same [run] |
| 4 | `SetProcessNotifyInterests` and `GetDevices` come. You refuse both | `SLSMainConnectionID` returns your id | evidence.md, same [run] |
| 5 | You leave `SetProcessNotifyInterests` unanswered | The client waits forever | processes.md [run] |
| 6 | You look at the message again | It has a reply port. The recording tool had missed the reply | wire-rules.md [mac]; processes.md [run] |
| 7 | What did `NewConnectionPort` carry? | The client's own port, which you put aside for chapter 7, and its bundle identifier | handshake.md [mac] |
| 8 | What is the id? | In Apple's reply the same number appears twice: as the port and as the id. For Apple it is the port's name. Yours can be any number but zero | evidence.md, "Connecting" [mac]; "Under Darling" [run] |
| 9 | The client quits. How do you know? | The kernel can tell you that nobody holds a send right any more | evidence.md, same [run] |
| 10 | You ask for that before you have given the right away, with a sync value of 0 | It fires at once. Ask with one above the make-send count | evidence.md, same [mac] |

- **Wrong belief, and why it is fair:** `SetProcessNotifyInterests` wants no reply. The recording has none.
- **Question to the reader:** does the client get its connection? No.
- **Bytes or code:** none.
- **What works now:** the client has a connection. `SLSConnectionGetPID` gives it its own process id.
- **Hook:** you start `launchservicesd` and then Calculator. It gets as far as making a window, but it asks for the display sixteen times.
- **What really happened:** one run on December 21, 2026, on Darling, against Sugarplum's server and the relay that holds its ports. The small client ran before Calculator. We don't claim that the endless wait was found by this experiment.
- **Gaps:** what the 0 and the 1 mean. Whether beat 10 also fires early on Darling. A test program with no bundle: what it sends as its identifier.
````

### 9.4 Checklist for the reviewer

**First pass: facts**

- [ ] Every statement about the app, a message, Mach or macOS has a source. Check it at the source, not on the sheet.
- [ ] Every guess in the sources is still a guess here, everywhere in the chapter.
- [ ] Every "on a Mac" is [mac] or [binary]. Everything from [run] is told as happening on Darling.
- [ ] The cause of each failure is the one in the sources. No cause was filled in where the sources give only a symptom.
- [ ] Numbers, ids, sizes and bytes match exactly. Numbers from different runs are not mixed: (171, 51) is Darling, (171, 157) is the recording.
- [ ] No sentence says why Apple did something. Search for: so that, in order to, designed, wanted, to avoid, for performance, because.
- [ ] Imagined sentences are only thoughts, expectations and attempts. Compare with the writer's own list.
- [ ] The imagined programmer could have known it: from a message, the recording, the binary or a run.
- [ ] The order of events is possible, and "What really happened" says where the real order differed.
- [ ] Every fact that matters is in the specification too, and the link goes to the right heading.

**Second pass: story**

- [ ] The scene has an event: something was tried and something came back.
- [ ] After the scene you can say the chapter's question in one sentence. So can the text.
- [ ] Cover the last third. Could a reader guess the answer from an early sentence? Then something gives it away.
- [ ] For each new term: is there a moment before it where the reader needs it? If not, move or delete it.
- [ ] No more than four new terms and about six routine names.
- [ ] No stretch over 200 words without the experiment.
- [ ] Delete a paragraph in your mind. If the next one still makes sense and the question is still answered, it was reference text.
- [ ] Each wrong step is marked as an experiment or a belief, and corrected in the same section.
- [ ] The main point stands alone in one or two sentences.
- [ ] The ending says what works and what doesn't, and doesn't explain the next problem.
- [ ] Read the headings alone. Do they tell the story?
- [ ] No list of goals, no praise for the reader, no drama.

**After corrections**

- [ ] Read it aloud once. Did a correction leave a sentence with two conditions in it? Move one to the specification.
- [ ] Word count, link check, and the diagram renders.
- [ ] The sheet is updated and kept. It shows which facts this chapter depends on.

**With a real reader.** Before writing chapters 4 to 14, give chapters 1 to 3 to one programmer who doesn't know Mach. Ask them two things a day later: what does a server have to do for a client to connect, and what was the surprise? If they remember only the surprise, the explanation is too weak. (Judgment. It is cheap, and no checklist replaces it.)

## 10. Decisions for the user

1. **Should "The big picture" go?** I recommend yes: half a page in the introduction, and the rest where it is needed. The other option is to keep it as an appendix called "The map".
2. **Fourteen chapters or ten?** I recommend fourteen short ones. Chapters 10 and 13 can wait. A shorter guide could end with chapter 9: a working Calculator with its menu bar.
3. **May the story say that it happens on Linux with Darling?** I recommend yes. The failures make no sense without it. It ties the guide to Sugarplum's setup a little more.
4. **How open should chapter 6 be?** The pixels come from outside the protocol, by code inside the app. I recommend saying so. The guide's best moment then has a caveat.
5. **Code.** I recommend small fragments and checkpoints. The alternative is a companion program that is built and tested for each chapter. It would be a project of its own.
6. **Recorded bytes for the checkpoints.** They come from our own recordings. Each one has to be looked at for personal details first, and the same files should serve the specification's test vectors.
7. **A real screenshot in the introduction.** The main repository already shows some in `docs/screenshots/`. They show Apple's software, and its README excludes that from our license. The book would need the same note.
8. **Rewrite the pilots or start with chapter 8?** I recommend chapter 8, "The missing second", as a trial of the new brief. Then the first three.

## 11. What I could not open or check

**Works and pages**

- **Crafting Interpreters**: the site timed out for several chapters. I read the author's source files on GitHub for Resolving and Binding, Closures and the Introduction, and link to the public pages. "A Map of the Territory" and "Garbage Collection" I read on the site.
- **Writing an OS in Rust**: I read the posts on the site.
- **The Wayland Book**: read as one page ([print version](https://wayland-book.com/print.html)). The links to its single sections I only tested for whether they answer.
- **Not opened**: a 2025 essay by a non-developer on tutorials written by developers (the site refused the connection; I read only the discussion on Hacker News), the Dolphin emulator's reports (blocked), and parts 3 and 5 of the M1 GPU series at their old address. Part 5 I read at the new one.
- **Learning research**: I had the full text of one paper, Mar and others, and read its main parts. For Sinha and Kapur, and for Wolfe and Mienko, I read the abstract. For the review of irrelevant details and the one on conversational style, a summary by the university and by the authors. Ashman and others I know only from a search engine's summary. Kirschner, Sweller and Clark (2006), the usual argument against learning by discovery, and Carroll's work on minimal manuals I could not open, so I don't rely on them.
- I found no study of narrative *technical documentation* as such. The claim that it works better is not proven.

**Our own material**

- **No failure exists in our sources** for chapter 2 (answering the first message) and for typing on the server's side. Chapter 5's and half of chapter 13's surprises were seen on macOS, not as failures of ours.
- Most failures were seen **once**, on one build, on Darling.
- I did not check facts against the recordings or the binary, only against the notes. In chapter 6 I took "it dropped its connection" and "0.2 seconds" from `evidence.md`.
- That Calculator fetched twice for each wakeup, once for the record and once to find the queue empty, fits 13 wakeups and 26 fetches. That is my guess. It isn't in the text above, and shouldn't be in the guide without a check.
- The word counts of the pilots are mine, without code blocks. The shares of story in other works are estimates by eye.
