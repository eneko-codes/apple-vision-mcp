<p align="center">
  <img src="extension/icon.png" width="128" height="128" alt="apple-vision-mcp icon">
</p>

# apple-vision-mcp

A local MCP server, written in Swift, exposing OCR and barcode reading to Claude through `Vision`. It ships
as a Claude extension.

No Finder, no Apple events, no network. Everything is a direct `Vision` call, gated by
one allow-list of folders chosen when the extension is installed. Nothing outside it is
reachable, by any tool.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | What it does |
|---|---|
| `vision_status` | Checks which folders this server may read and whether macOS actually lets it reach them. It reads no file contents. |
| `vision_ocr` | Runs Vision's text recognition over one image (PNG, JPEG, HEIC, TIFF…) or over the pages of one PDF, rendering each page first. It is much slower and less accurate than reading a PDF's own text layer. Recognition takes seconds a page: a call that passes 90 seconds starts no further page, one not finished after 150 seconds is abandoned with an error, and a page being recognised cannot be interrupted. |
| `vision_read_barcodes` | Runs Vision's barcode detection over one image (PNG, JPEG, HEIC, TIFF…) or over the pages of one PDF, rendering each page first; it reads pages 1–50 unless told otherwise. It opens no URL that a code holds. A call that passes 90 seconds starts no further page, one not finished after 150 seconds is abandoned with an error, and a page being scanned cannot be interrupted. |

## Install

### Requirements

- macOS 26 or later
- Swift 6.0 or later (Xcode 26 ships it)
- A code signing identity. Ad-hoc works, but every rebuild then asks for permission
  again — see Signing.

### Build and install

Releases on GitHub carry the source only, with no package, so you build the package yourself. With Xcode or its command line tools installed, run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, signs it and writes `dist/apple-vision-mcp.mcpb`. Then open `dist/apple-vision-mcp.mcpb` with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

### Signing

The Swift build leaves a signature made by the linker. macOS treats a binary signed that way as signed by nobody and never shows it a permission dialog, so the packaging script always signs the binary again.

Unless told otherwise, it signs ad hoc: a signature with no certificate behind it. That is enough for macOS to run the server and to ask for the permissions it needs. But an ad-hoc signature carries no designated requirement, so macOS ties each permission to the hash of that one binary and asks again after every rebuild.

To keep permissions across rebuilds, sign with a certificate of your own: set `MCPB_SIGN_IDENTITY` to its name or its hash before running the script. Moving from ad hoc to a certificate, or from one certificate to another, costs one fresh round of permission dialogs.

### Set up

#### Configure the read scope

`read_roots` is not a preference with a sensible default, it is the security boundary
itself. In Claude Desktop → Settings → Extensions → Vision, set
**Folders Claude may read** — Claude can run OCR and read barcodes on anything inside these; nothing
outside them is reachable at all. There is no hardcoded fallback like `~/Documents` — an
unconfigured install reaches nothing, deliberately, rather than reaching folders nobody
chose.

#### Grant the permission

The first call that touches a folder raises the macOS consent dialog for it, one dialog
per top-level location, under System Settings → Privacy & Security → Files and Folders.
The embedded `Info.plist` declares separate usage descriptions for Desktop, Documents,
Downloads, removable volumes and network volumes, each with its own switch there. A read
root anywhere else (iCloud Drive, `~/Code`, another user's folder) falls under **Full
Disk Access** instead, which has no per-folder prompt and has to be granted by hand.

A root that is configured but never actually reached will not prompt. `vision_status`
probes every configured root and reports what it found.

If no dialog ever appears:

```bash
otool -P extension/server/apple-vision-mcp | grep UsageDescription
```

## Known limits

- **No PDF text, outline or metadata.** `vision_ocr` only ever rasterizes a PDF page to
  pixels. A PDF's own text layer is not read here at all.
- **A payload is data, not a command.** The text inside a QR code is whatever its author
  put there. It is returned as text and nothing here opens a link it holds.
- **Vision's recognition is what it is.** The request runs with language correction on and
  keeps the top candidate per line; beyond that this server does no reordering and no
  confidence filtering.

## Development

```bash
swift build
swift test
```

The scope tests run against a modelled store whose recognition calls throw, so a scope
test that accidentally reached a file fails loudly rather than quietly passing; the
bounds tests drive every tool through an invented document held in memory. The tests
that exercise Vision itself draw their own QR codes, barcodes and PDF pages into a
directory they create under `$TMPDIR` and remove before they return. No test touches a
real document: see the data rule at the top of `CLAUDE.md`.

Manual verification against real files is the owner's job, by hand, with MCP Inspector.

## Licence

MIT.
