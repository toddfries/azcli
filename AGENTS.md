# Agent rules

This repo follows **agent-core**, the shared base rules for any bot, agent or code project.
Read them first: `gotd-scm0:fdh/agent-core` (local clone on this host: `/home/todd/git/sw/agent-core`), starting with `index.md`, then `load-protocol.md`.
Repo-specific rules below override nothing in agent-core except where agent-core says local rules decide.

Session state: `.agent/session-state.md`. Deferred work: `future-todo.md`. Project crib: `AI-CRIBNOTES.txt`.

## Local rules

# Agent / contributor notes

## License (required on all Perl)

This tree is licensed under the ISC-style terms in `LICENSE` (same notice as `bin/azcli`).

**Every new or edited Perl source must carry the full copyright + permission + disclaimer header** near the top of the file:

- `bin/*` scripts (after the shebang)
- `lib/**/*.pm`
- `t/**/*.t`
- any new `*.pl` / `*.pm` / `*.t`

Canonical header (keep text identical):

```perl
# Copyright (c) 2026 Todd T. Fries <todd@fries.net>
#
# Permission to use, copy, modify, and distribute this software for any
# purpose with or without fee is hereby granted, provided that the above
# copyright notice and this permission notice appear in all copies.
#
# THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
# WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
# MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
# ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
# WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
# ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
# OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
```

`prove -l t/license.t` fails if a Perl file under `bin/`, `lib/`, or `t/` is missing the notice.

Do not invent a different license text for new modules.

## Other project rules

- **Default is read-only (GET only).** Inventory, compare, status, wait, and activity log never mutate Azure.
- **Writes require an explicit opt-in** so a casual `azcli …` cannot create/update/delete by accident:
  - CLI global flag: `azcli --rw <command> …` (also `--read-write`)
  - Or env: `AZCLI_RW=1` (same effect for the process)
  - Without that, a non-GET ARM call dies with a clear error from `Azure::Http`. The Cost Management query and the Resource Graph resources query are reads and are allowed without `--rw`.
  - Prefer dedicated commands (`vm power`, lab scripts) over raw `rest`; use `azcli --rw rest` only when you know the API.
  - Writes still need Azure RBAC (Contributor etc.); OAuth alone is not enough.
  - Never commit secrets, real tenant/sub IDs, or client resource names from write experiments.
- Keep real tenant/subscription IDs and client resource names out of git; use `conf/azcli.local.json` and other gitignored `*local*` files.
- Prefer token-efficient `apidocs/` topics; open only the topic file(s) needed.
- Expand regression tests (including negatives) when behavior changes.
