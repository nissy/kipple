# Kipple MCP integration

[日本語](MCP.ja.md)

Use the Model Context Protocol (MCP) to send text from an AI assistant to Kipple. Kipple saves the items to your history and copies the first one to the macOS clipboard. You can also ask it to show individual items as desktop notes.

The integration gives clients write-only access. They cannot read your clipboard or saved history, or paste into another app on your behalf.

## Set up your client

1. In Kipple, open **Settings → AI Integration** and turn on **Accept connections from AI clients**.
2. For Codex or Claude Code, choose **Copy add command** in the corresponding row and run it in Terminal with that CLI installed. For other clients, choose **Copy configuration JSON** and paste it into the client’s MCP settings.
3. Ask your assistant to “Save this reply to Kipple.” The reply will appear in your history and be ready to paste.

The configuration points to the helper bundled with Kipple. You can use the same configuration in multiple clients without entering a token, connection ID, or connection name. It stays valid if you turn MCP off and on. If you move the app, copy the configuration again to pick up the new path.

For a client that uses JSON, the configuration looks like this when Kipple is installed in Applications. Adapt the surrounding structure to your client’s configuration format.

```json
{
  "mcpServers": {
    "kipple": {
      "command": "/Applications/Kipple.app/Contents/Helpers/KippleMCP"
    }
  }
}
```

Clients that support MCP bundles can also use the `.mcpb` package. It includes the signed helper and requires no credentials.

## Add items

Kipple exposes one tool, `kipple_add_items`. Here is a request that saves a reply and displays it as a desktop note.

```json
{
  "requestId": "dfd42916-d841-4785-98a1-06e49169714a",
  "items": [
    {
      "content": "Thanks for the update. Friday works for me.",
      "title": "Draft reply",
      "desktopNote": true
    }
  ]
}
```

| Field | Meaning |
| --- | --- |
| `requestId` | A UUID for this request. Reuse it when retrying the same request within 24 hours. |
| `items` | An array of 1 to 50 items. |
| `content` | Required for each item. Send the exact text to save, up to 80,000 Unicode code points. |
| `title` | An optional title of up to 120 Unicode code points. |
| `desktopNote` | An optional boolean. Set it to `true` to show the item as a desktop note. The default is `false`. |

Each item accepts only `content`, `title`, and `desktopNote`. Unknown fields return `INVALID_INPUT`. Send the text itself. The tool does not read from file paths or append text to an existing item.

The text limit counts Unicode code points, as JSON Schema does. A Japanese character or a single-code-point emoji counts as one. Combining marks and multi-code-point emoji count once per code point. For example, 80,000 four-byte, single-code-point emoji fit in one item (320,000 UTF-8 bytes). There is no separate 256 KiB limit per item.

Kipple rejects empty text, text containing NUL, and text over the limit. It does not truncate or split items. If any item is invalid, the entire batch is rejected before the clipboard is changed. The JSON request limit is 24 MiB, and the combined item text limit is 16 MiB in UTF-8.

Kipple saves every item to history with its text, title, source (`MCP`), and original creation time. It then copies the first item’s text. If a requested note with the same text is already open, Kipple brings it to the front for two seconds.

When an item matches existing text, Kipple keeps its ID, categories, and original creation time. Omitting `title` preserves the existing title. You can rename an item in its history details without changing the clipboard or the order of your history.

## Retries and results

Kipple keeps request records for 24 hours. Retrying with the same `requestId` and payload returns the saved result without adding the items, copying the text, or showing the notes again. Reusing the ID with a different payload returns `REQUEST_ID_CONFLICT`. Responses omit item text and titles.

Saving history and updating the macOS clipboard are separate operations. If copying fails after the items have been saved, the status is `clipboard_failed`. If Kipple cannot confirm the outcome of the clipboard write, it returns `clipboard_unknown`.

For each requested note, the item’s `desktopNote` result is `posted`, `failed`, or `unknown`. If the copy succeeds but a note fails to appear, the overall `status` is `desktop_note_failed`.

Turning off MCP stops pending operations. Kipple checks that the integration is still enabled just before writing. Items already saved remain in history.

## Local communication

The client communicates with the helper over standard input and output. The helper connects to Kipple through a Unix domain socket restricted to the current user (mode `0600`). Kipple checks the connecting user and opens no HTTP or TCP port. Local programs running as that user are trusted while MCP is enabled. There is no per-client authentication or revocation, and MCP clients cannot use the integration to read files.

Kipple does not generate or store connection tokens or access the Keychain for this integration. It writes only the submitted text to the clipboard and uses no tracking markers or internal signing keys. To recognize retries, Kipple stores a SHA-256 digest of the request alongside its result in the local database. Legacy connection settings and storage formats are unsupported and are not migrated.
