# Domain Docs

How the engineering skills should consume this repo's domain documentation when exploring the codebase.

## Before exploring, read these

- **`decision.md`** at the repo root: the record of every settled decision, grouped by date. Read it before proposing or changing anything, and before asking the human a question it may already answer. This repo keeps no `docs/adr/`. A new decision becomes a dated line in `decision.md`, never an ADR file.
- **`GLOSSARY.md`** at the repo root, once it exists. It does not exist yet: the `/domain-modeling` skill (reached via `/grill-with-docs` and `/improve-codebase-architecture`) creates it when a term actually gets resolved. Until then, proceed silently; don't flag its absence or suggest creating it upfront.

## File structure

Single-context repo:

```
/
├── AGENTS.md
├── decision.md     ← settled decisions, by date
├── GLOSSARY.md     ← created when the first term is resolved
├── bin/
├── lib/
└── docs/
```

## Use the glossary's vocabulary

When your output names a domain concept (in an issue title, a refactor proposal, a hypothesis, a test name), use the term as defined in `GLOSSARY.md`. Don't drift to synonyms the glossary explicitly avoids.

If the concept you need isn't in the glossary yet, that's a signal: either you're inventing language the project doesn't use (reconsider) or there's a real gap (note it for `/domain-modeling`).

## Flag decision conflicts

If your output contradicts a line in `decision.md`, surface it explicitly rather than silently overriding:

> _Contradicts `decision.md` (2026-12-24, north-star changes only through Kun-approved pull requests), but worth reopening because…_

AGENTS.md rule 2 allows asking again when a premise has changed, with the reason.
