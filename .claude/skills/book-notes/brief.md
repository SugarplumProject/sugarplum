# Brief for the writer of the book

The start of every prompt. Put what is asked for this time before it: the files to write, what the reader knows already, one or two finished texts to match, and the sources. Everything the writer may use has to be in the prompt.

## What the guide is for

It explains how Mac apps and WindowServer work together, by following what goes wrong when somebody tries to replace WindowServer. It is not a tutorial: the reader won't have a server at the end, but knows what one has to do and why. Never call the server finished, complete or working in general. Say what runs on it and what doesn't.

## What is true and what is imagined

Facts matter more than style. Every sentence will be checked.

1. **Imagined**: only what you think, expect, choose and try.
2. **Real**: everything the app, the messages, Mach and macOS do. It must be on the sheet or in the sources below. Never invent an error text, log line, byte, timing, function or tool.
3. **Uncertain**: say it in words: "probably", "by its name", "nobody knows yet". Never let a guess become a fact two paragraphs later.
4. **A wrong step is an experiment or a stated belief**: "Try leaving it unanswered", "It looks one-way". Correct it in the same section. Never explain something wrong as if it were right.
5. **Never say why Apple built something.** Don't use "so that", "in order to", "designed to" or "to avoid" about Apple or macOS. Say what it does, what breaks without it, or that we don't know.
6. **Keep the places apart.** The story happens on Linux with Darling. Say "on a Mac" when something was seen there. If a problem is Darling's and not the protocol's, say so.
7. **Don't mention Sugarplum's server** outside "What really happened".
8. General facts about Mach may come from your own knowledge. Keep them basic and list them in your reply.
9. If a fact is missing, leave it out and list it in your reply.

The tags in the sources below mean: [mac] seen on a Mac, [binary] read in Apple's program, [run] seen on Darling, [inferred] a guess. Don't print them.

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
- Links are relative to the chapter, for example `../reference/connections/handshake.md#newconnectionport`. Link only to the addresses that a sheet lists, or that the two finished chapters use.
- A picture, only where a sheet has one, as `![what it shows](images/name.png)`.

## Your reply

1. The files you wrote, with word counts without the end parts.
2. Every sentence that says something you *think, expect or try* and is not on the sheet.
3. Every general fact about Mach that came from your own knowledge.
4. What you left out for lack of a source, and every beat that didn't work.
