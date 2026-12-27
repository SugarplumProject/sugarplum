---
name: book-notes
description: Takes entries out of the notes queue in macos-internals and works them into the book "Inside the macOS Desktop" - sorts them, checks them against the evidence, has the prose written, fact-checks it, and opens a pull request. Use when the user types /book-notes.
argument-hint: "[topic]"
disable-model-invocation: true
---

# From the queue into the book

The queue is `macos-internals/notes/` ([how entries look](https://github.com/SugarplumProject/macos-internals/blob/main/notes/README.md)). The book is `macos-internals/src/`. `$ARGUMENTS` can name one topic. Otherwise start with an overview.

Work in a worktree and a branch, as [`/work-session`](../work-session/SKILL.md) does, and follow [`AGENTS.md`](../../../AGENTS.md).

## 1. Overview

Read the whole queue. Say how many entries each topic has, which belong together, which contradict each other or the book, and which are out of date. Suggest what is worth doing now. A handful of entries that belong to one page is a good size. **The user picks.**

## 2. Decide where each fact goes

| Entry | Place |
| --- | --- |
| A fact somebody would look up | [The desktop](https://github.com/SugarplumProject/macos-internals/blob/main/src/desktop/overview.md), the reference or an appendix. Short, with its mark. Write it yourself |
| Something with a failure and a turn in it | The guide, as a chapter or a part of one |
| A fact about a message | `skylight-protocol/definitions/` |
| Already in the book, or of no use to a reader | Nowhere. Say why in the commit |

Check each entry against its source before you use it. If the source is gone, the fact keeps only the mark that it still deserves. Look in the book first: a fact has one place, and other pages link to it.

Show the user the list of facts with their places, and for the guide a **story sheet**: the scene, the wrong idea, what turned it, the main point, the new terms, the quiz, and the evidence for each beat. **Wait for approval.**

## 3. Have the prose written

Only for the guide. Its prose is written by Gemini Neon through `agy`.

1. Build one prompt: what to write, [`brief.md`](brief.md), one or two finished chapters as a model of the voice, the sheets, and the sources. Keep it in the gitignored `logs/`.
2. Search it for names, home folders, addresses and host names.
3. **Ask the user right before sending it, every time.** Approval of the sheet is not approval to send.
4. Send it in the background, from a new folder in `logs/`:

```bash
agy --model gemini-4-neon-high --mode plan --sandbox --new-project --print-timeout 10m \
    --output-format stream-json -p "$(cat ../prompt.txt)" > stream.jsonl 2> err.txt
```

The text is in `result` in the last line. Keep the original beside the corrected version.

## 4. Check it

- An Opus subagent that didn't write the sheet checks every claim against the raw evidence, corrects what is wrong with as few changes as possible, and reports each change with its source. Tell it that the sheet can be wrong too. One such agent at a time.
- Read all changes yourself.
- Quizzes and exam questions: the checker answers them from the chapters alone first.

## 5. Put it in the book

- The pages, `SUMMARY.md`, new words in `src/terms.md` and `preprocessor/terms.toml`.
- Remove the entries from the queue in the same commit.
- `just check` in `macos-internals`. Look at the changed pages in a browser.
- A new screenshot is public: show it to the user, and use it only after a yes.

Then report, **wait for approval**, commit, push the branch and open the pull request.
