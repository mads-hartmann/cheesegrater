# mdq

> Short for "markdown query" — a small browser for a folder of markdown.

An HTTP server built with OCaml using the Jane Street stack (Async, Core,
cohttp-async). It serves one folder of markdown files as server-rendered HTML:
directories render as listings, and `.md` files render to HTML with
[cmarkit](https://erratique.ch/software/cmarkit). There is no client-side
JavaScript — each request returns a complete page.

## Usage

```bash
mdq <folder>
```

The folder may also be supplied via the `DOCS_PATH` environment variable, which
is how the systemd unit configures it.

### Routing

- The configured folder is mounted at the site root (`/`).
- A directory containing `index.md` renders that file, mirroring the
  `index.html` heuristic of a static server; otherwise it renders a listing of
  its subfolders and markdown files.
- The folder structure maps directly onto URL paths. Both the clean URL
  (`/installation`) and the explicit file (`/installation.md`) resolve to the
  same page, so relative links inside a rendered document work.

Path traversal (`..`) is rejected, and the markdown is rendered with cmarkit's
safe renderer (raw HTML blocks and unsafe link schemes are stripped).

### Frontmatter

A page may begin with a YAML frontmatter block fenced by `---` lines:

```markdown
---
title: Getting started
tags: [docs, intro]
---

# Body starts here
```

The block must start on the first line and is closed by the next `---` (or
`...`). Its fields are parsed and shown as a metadata table above the rendered
body. A `title` field, if present, sets the page title (otherwise the title is
the first `# H1`, then the file name). A malformed or unterminated block is
left as ordinary markdown rather than failing the page.

### Browsing by type and tags

The `type` and `tags` frontmatter fields are treated specially so a folder of
markdown can be navigated as a small knowledge base:

- In a **directory listing**, each page shows its `type` and `tags` next to the
  title as pills.
- In a **rendered page**, the `type` and `tags` rows in the metadata table are
  links.
- Clicking any of these opens a **browse page** (`/-/browse?key=<field>&value=<value>`)
  listing every page in the served folder whose `type` or `tags` contains
  that value. Matching is case-insensitive, and list values (`tags: [a, b]`)
  are matched per element.

### Searching

Every page includes a search form. Plain text searches across document titles,
paths, and markdown body text:

```text
upgrade
```

Prefix a query with `title:` to search titles only:

```text
title:installation
```

Search results render as the same one-column document list used for directory
and metadata browse pages: title, path, metadata chips, and a short excerpt.
The search index is built lazily in memory on first use so repeated searches are
fast within a running server process.

## Endpoints

- `GET /` and any other path — the rendered page or directory listing for that
  URL (a `404` page if nothing resolves)
- `GET /-/browse?key=<tags|type>&value=<value>` — a listing of every page whose
  `tags` or `type` frontmatter contains `value`
- `GET /-/search?q=<query>` — a full-text search listing; `title:<query>`
  searches titles only
- `GET /health` — returns `200 OK` with `{"status":"ok"}`
- `GET /version` — returns `200 OK` with `{"version":"<version>"}`

## Architecture

- `bin/` — Native OCaml server (Async + cohttp-async). Resolves the request
  path, renders the page or listing, handles search and metadata browse routes,
  and returns a complete HTML document (layout and inline CSS).
- `lib/` — `docs.ml` defines the content types; `docs_fs.ml` resolves URL
  paths against the configured folder (index heuristic, listings, traversal
  guard), walks the tree to answer `type`/`tags` queries, and builds the lazy
  in-memory search index; `markdown.ml` wraps cmarkit; `frontmatter.ml` splits
  and parses the optional YAML frontmatter block, keeping list values as
  individual items so they can be queried and linked.

If client-side behavior is ever needed, add a separate static script and
reference it from the page shell in `bin/main.ml`.

## Environment variables

| Variable | Default | Description |
|-----------|---------|-------------|
| `PORT` | `8080` | Port to listen on |
| `DOCS_PATH` | — | Folder to serve (alternative to argv) |

## Development

Requires [devenv](https://devenv.sh/).

```bash
devenv shell                   # enter the dev environment
dune build bin/main.exe        # compile the server
dune exec bin/main.exe -- ../../docs
```

The Ona `mdq` service is configured for heavier local testing. It clones or
updates [`mads-hartmann/memory`](https://github.com/mads-hartmann/memory) over
SSH into the local cache and serves the repo's nested `memory/` folder:

```bash
gitpod automations service start mdq
```

Set `DOCS_PATH=/path/to/markdown` before starting the service to serve a
different folder. If the memory repository is not available to your GitHub SSH
identity, use `DOCS_PATH` to point at another markdown corpus.
