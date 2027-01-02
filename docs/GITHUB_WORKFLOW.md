# GitHub issues and project workflow

How the orchestrator keeps the public [Sugarplum project](https://github.com/orgs/SugarplumProject/projects/1) current. The always-on rules are in [AGENTS.md](../AGENTS.md#github-issues--project). GitHub is the only place for status, plans and gaps; [what is where](../ROADMAP.md).

- **Working**: set the issue **In progress** when you start and reference it in commits (`Refs #n`). Only after its **Done** test is verified, write `Closes #n` in the pull request, or close it, with a short comment on what ran. Then move issues it was blocking out of **Blocked**. Work that stops goes back to **Ready** or **Blocked**, with a comment that says where to resume.
- **New work or defects**: check for an existing issue first. Give a new one a milestone (`0.1.0 Alpha`, `1.0.0-beta.1`, `After 1.0`; none for unscheduled defects), a [type and fields](#type-and-fields) (Priority, Size, Area, Fix in), the labels that apply (`release-gate`, `documentation`, [`parity`](#the-parity-label), [`user-visible`](#the-user-visible-label)), and in the project a Status (Backlog, Ready, In progress, Blocked, Done) and, for goals, Roadmap order. Use sub-issues and "blocked by" for dependencies, and split a goal only when work on it starts.
- **Goals**: the issue's body holds the whole plan: what and why, the steps, cost and main risk, and **Done when**. Change the body when the plan changes, and say why in a comment. Dependencies are "blocked by" links, not text. The goals of 1.0 are those in the milestone `1.0.0-beta.1`.

## Type and fields

Every open issue has a type and all four fields. They belong to the organization and are stored on the issue, and the project shows the same [fields](https://docs.github.com/en/issues/planning-and-tracking-with-projects/understanding-fields/about-issue-fields). Don't add labels or project fields for them.

- **Type**: Goal (a numbered roadmap goal), Bug, Feature (new or better behavior or code) or Task (the rest, such as documentation or a release check).
- **Priority**: P0 current milestone, P1 next release requirement, P2 the rest.
- **Size**: S, M, L or XL.
- **Area**: the part of the desktop that is affected, one or more: WindowServer, Session, Apple services, Darling runtime, Harness, Packaging. SkyLight is for closed issues only.
- **Fix in**: the repositories that the fix goes in, since all issues are here: sugarplum, rust, compat, darling, skylight-protocol, macos-internals or unknown.
  - Give an issue every repository that really needs a change. A moved pin, a test run or a routine update of the docs does not count.
  - darling covers all [our Darling forks](DARLING_FORKS.md).
  - Use unknown when the cause or the place is not known, instead of guessing. Replace it once it is.
  - An audit issue gets the repositories of the audit itself. Its fixes have issues of their own.

`gh project item-list` leaves the fields out (`gh` 2.107). List the open issues with them like this:

```bash
gh api --paginate 'repos/SugarplumProject/sugarplum/issues?state=open&per_page=100' --jq '.[] | select(.pull_request | not) | [.number, .type.name, (.issue_field_values // [] | map({(.issue_field_name): (.single_select_option.name // ([.multi_select_options[]?.name] | join(",")))}) | add | .Priority, .Size, .Area, ."Fix in"), .title] | @tsv'
```

Set them on issue N like this. The IDs are Priority, Size, Area and Fix in, and a field that is left out keeps its value:

```bash
gh api -X PATCH repos/SugarplumProject/sugarplum/issues/N -f type=Bug
gh api -X POST repos/SugarplumProject/sugarplum/issues/N/issue-field-values --input - <<< '{"issue_field_values": [{"field_id": 51307904, "value": "P2"}, {"field_id": 52052497, "value": "S"}, {"field_id": 52052855, "value": ["Harness"]}, {"field_id": 52052856, "value": ["rust", "sugarplum"]}]}'
```

## The `parity` label

Use `parity` when Sugarplum's observable behavior differs from Big Sur's, known or suspected, and **Done** means matching Big Sur. It goes alongside the type.

Behavior is **observable** if something outside our code can tell the difference, given the same input and an equivalent setup:

- **A user**: what is on screen, what input does, what gets saved.
- **Unmodified Apple code or any other Mac program**: return values, error codes, replies, events and their fields, order, notifications, shared memory, and side effects such as a window's position. This counts even if no user would notice.

As a test: could a Mac program, or a person using it, tell this apart from Big Sur?

**Known** means there is Big Sur evidence. **Suspected** means the issue names a specific case where the results would differ; a field nobody understands yet is not enough. Audit issues and trackers that collect such differences get the label too.

These do not count:

- **How we get the result**: the Mach relay, our crates, the software rendering, Darling's internals. If such a choice leaks out, the leak counts.
- **Values that vary on Big Sur too**: exact window IDs, pids, timestamps. Their rules do count, such as whether IDs are reused.
- **Correct differences in setup**: reporting the real display instead of the reference VM's is parity.
- **Speed alone**, unless it changes the outcome, such as a dropped click or a timeout.
- **Whole features**, which Goal issues track, and harness or audit tooling.

## The `user-visible` label

Use `user-visible` when a person using the desktop, without developer tools, would notice that the issue is fixed: what is on screen, what input does, missing features, crashes and delays. It goes alongside the type, and alongside `parity` if both apply.

Leave it off Goals, harness work, and audits and trackers; label the issues split from them instead. If no visible symptom is known, leave it off until one is.
