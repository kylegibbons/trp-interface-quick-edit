# Agent Instructions

## Context management
- Read only files relevant to the current task.
- Use targeted searches before reading entire files.
- Do not scan generated files, dependencies or build artifacts.
- Read architecture documentation only when relevant.
- Do not repeat information already present in documentation.

## Implementation
- Make minimal, targeted changes.
- Do not refactor unrelated code.
- Follow existing project conventions.
- Use language server tools when available.

## Validation
- Run targeted tests before the full test suite.
- Limit command output to relevant diagnostics.
- Stop after two unsuccessful attempts at the same fix.
- Report blockers rather than repeatedly retrying.

## Completion
- Update tasks/current.md when appropriate.
- Record significant architectural decisions.
- Provide a concise summary of changes.

- Don't use python