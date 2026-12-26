# Domain documents

The repository is one context: one glossary and one list of decisions for all crates,
packages and apps.

## Read before working in an area

- `GLOSSARY.md` at the root, if it exists. It is created when the first term is settled.
- [`plans/README.md`](../../plans/README.md): the owner's numbered decisions (P1, P2, …).
  They take the place of architecture decision records; there is no `docs/adr/`.
- [`docs/architecture/contracts.md`](../architecture/contracts.md): the invariants every
  change keeps, and
  [`security-decisions.md`](../architecture/security-decisions.md): the accepted limits.

## Use the words of the glossary

Name a concept as `GLOSSARY.md` does, in tickets, tests and code. The glossary defines
terms only; it holds no implementation details and no decisions.

## Decisions

- When work contradicts a P row or a contract, say so and ask; do not override it.
- A new decision is proposed to the owner as the text of a P row. It is added to
  `plans/README.md` only after the owner agrees.
