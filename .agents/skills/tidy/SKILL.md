---
name: tidy
description: Refactor and tidy OCaml code to be more idiomatic, maintainable, and concise. Use when asked to run tidy, clean up OCaml code, reduce duplication in .ml/.mli files, simplify Option/Result handling, improve monadic style, or make OCaml modules easier to maintain.
---

# Tidy OCaml Code

Analyze OCaml code and make focused refactors that improve idiomatic style,
maintainability, and concision without changing behavior.

This skill was adapted from the `tidy` command in
`avsm/ocaml-claude-marketplace`.

## Workflow

1. If the user gives a file or directory, inspect only that scope. Otherwise,
   find all `.ml` and `.mli` files in the repo.
2. Read enough surrounding code to understand local style, dependencies, and
   tests before editing.
3. Prioritize high-signal changes:
   - Code duplication.
   - Verbose Option/Result handling.
   - Manual monadic error propagation.
   - Module hygiene problems.
   - Nested conditionals that pattern matching would make clearer.
4. Keep edits behavior-preserving and scoped. Do not rename modules or change
   exposed interfaces unless the improvement is clearly worth the blast radius.
5. Verify with the repo's existing OCaml build or higher-level repository check.
   Prefer checked-in tasks or wrappers when present.

## Refactor Targets

### Option and Result Patterns

Look for verbose matches that can be clearer with combinators:

```ocaml
match get_value () with
| Some x -> Some (x + 1)
| None -> None
```

Prefer:

```ocaml
Option.map (fun x -> x + 1) (get_value ())
```

Use `Option.value`, `Option.value_map`, `Option.bind`, `Result.map`, and
`Result.bind` where they improve readability. Keep explicit matches when they
make branching clearer.

### Jane Street PPX Monadic Syntax

Look for deeply nested matches on `Result`, `Option`, `Deferred`, or project
monads. In this repo, prefer the Jane Street PPX forms already enabled by
`ppx_jane`, such as `let%bind`, `let%map`, `match%bind`, and `match%map`.
Do not introduce binding operators such as `let*` or `let+` unless the
surrounding code already uses them.

### Pattern Matching vs Conditionals

Replace nested `if` chains only when a `match` with guards is clearer. Avoid
turning simple predicates into ceremonial pattern matches.

### Code Duplication

Factor repeated error handling, rendering, parsing, or resource-management
loops into small helpers when doing so reduces real complexity. Keep helpers
near their call sites unless the repo has a stronger placement convention.

### Module Hygiene

Flag, and only carefully fix, issues such as:

- Generic module names like `Util`, `Helpers`, or `Common`.
- Unlabeled boolean arguments in public APIs.
- Exposed records where an abstract `type t` would better preserve invariants.
- Missing pretty-printers for central types.
- Public functions whose types would be clearer with explicit annotations.

## Reporting

When presenting work, list the files changed and the kind of tidy performed.
Mention any suggestions intentionally left unapplied because they need broader
design review.
