# Project Instructions

## General rules

* Before making changes, inspect the relevant parts of the repository.
* Do not modify unrelated files.
* Prefer small, focused changes over unnecessary refactors.
* Reuse existing abstractions and project conventions.
* Do not introduce new dependencies unless necessary.
* Never hardcode secrets, API keys, passwords, tokens, or credentials.
* Never edit `.env` files unless explicitly requested.
* Keep existing functionality working unless the task explicitly changes it.

## Workflow

1. Understand the existing implementation.
2. Identify the relevant files.
3. Explain the intended change briefly.
4. Make the changes.
5. Run the relevant tests, type checks, linting, or build commands.
6. Fix issues caused by the changes.
7. Summarize exactly what changed.

## Code quality

* Follow the existing formatting and naming conventions.
* Keep functions/components reasonably focused.
* Avoid duplicate logic.
* Prefer existing utilities before creating new ones.
* Handle errors explicitly.
* Add or update tests for behavior changes.

## Repository safety

* Never run destructive git commands such as `git reset --hard` unless explicitly requested.
* Do not delete large numbers of files without explaining why.
* Do not overwrite unrelated user changes.
* Do not commit changes unless explicitly requested.

## Before large changes

For changes affecting many files or architecture:

* inspect the current architecture first
* identify dependencies between affected components
* make a short implementation plan
* then execute the plan incrementally
