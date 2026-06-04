# mdq Design Notes

## Direction

mdq should feel like a single-column document database for Markdown: fast,
plain, durable, and slightly retro. The interface should read as a local wiki
or archive index rather than a dashboard or publishing site.

## Aesthetic

- Stone-paper background with off-black text.
- Muted ink colors for metadata, paths, and helper text.
- Classic wiki blue for links and primary actions.
- Prefer whitespace, indentation, and type contrast over horizontal rules.
- Square-edged controls; keep radius small.
- Monospace for paths, metadata keys, tags, and query syntax.
- No decorative panels, hero sections, or multi-column app chrome.

## Layout

Use one centered column. Search, filters, listings, and rendered documents
should stack vertically in the same flow.

The page order is:

1. Small `mdq_` masthead.
2. Search/title query form.
3. Compact list of matching documents.
4. Rendered document content when viewing a page.
5. Quiet footer with corpus totals.

## Document Lists

Document lists should look like an index or ledger:

- Title first.
- Metadata chips for `type` and `tags`.
- Short excerpt when the list comes from search.
- Separation comes from rhythm and metadata weight, not rule lines or card boxes.

Lists should be filterable with frontmatter metadata. `type` and `tags` are the
first-class metadata fields for now.

## Search

Search is the primary interaction.

- Plain text searches both title and body.
- `title:<term>` searches title only.
- Title matches rank higher than body matches.
- Search results should preserve the same metadata filters as directory and
  browse lists.

## Markdown Rendering

Rendered Markdown should stay document-like:

- Restrained heading scale.
- Lists should be easy to scan.
- Code blocks should feel like terminal output on paper.
- Tables should feel database-like: tight and readable without heavy row rules.
- Frontmatter appears as a compact metadata strip before the document body.

## Footer

The footer should stay quiet and factual. It shows the total number of notes and
unique tags in the currently served corpus.
