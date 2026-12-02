# Kipple MCP integration

[日本語](MCP.ja.md)

Use the Model Context Protocol (MCP) to send text from an AI assistant to Kipple. Kipple saves the items to your history and copies the first one to the macOS clipboard. In v2.3.1, you can also ask it to show individual items as desktop notes.

The integration gives clients write-only access. They cannot read your clipboard or saved history, or paste into another app on your behalf.

## Set up your client

1. In Kipple, open **Settings → AI Integration** and turn on **Accept connections from AI clients** (**Enable MCP** in v2.2.10).
2. For Codex or Claude Code, copy the add command for your CLI and run it in Terminal with that CLI installed. For other clients, copy the configuration JSON and paste it into the client’s MCP settings.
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

Kipple.app includes the helper used in this configuration. Compatible clients can also use a separately built `.mcpb` bundle. The v2.2.10 release does not include a standalone `.mcpb` download.

## Add items

Kipple exposes one tool, `kipple_add_items`. This request saves a draft reply to history and copies it to the clipboard.

```json
{
  "requestId": "dfd42916-d841-4785-98a1-06e49169714a",
  "items": [
    {
      "content": "Thanks for the update. Friday works for me.",
      "title": "Draft reply"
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
| `desktopNote` | In v2.3.1, add `"desktopNote": true` to show the item as a desktop note. The default is `false`. Omit this field in v2.2.10. |

Fields your version of Kipple does not recognize return `INVALID_INPUT`. Send the text itself. The tool does not read from file paths or append text to an existing item.

The text limit counts Unicode code points, as JSON Schema does. A Japanese character or a single-code-point emoji counts as one. Combining marks and multi-code-point emoji count once per code point. For example, 80,000 four-byte, single-code-point emoji fit in one item (320,000 UTF-8 bytes). There is no separate 256 KiB limit per item.

Kipple rejects empty text, text containing NUL, and text over the limit. It does not truncate or split items. If any item is invalid, the entire batch is rejected before the clipboard is changed. The JSON request limit is 24 MiB, and the combined item text limit is 16 MiB in UTF-8. If the entries in the batch that count toward your history limit would exceed that limit on their own, Kipple returns `CAPACITY_EXCEEDED`.

After saving the items, Kipple clears any active paste queue when it copies the first item’s text. In v2.3.1, if you set `desktopNote` to `true` and a note with that text is already open, Kipple brings it to the front for two seconds.

Items with identical text share one history entry. If two items in the same request have the same text but their titles differ after merging, the entire request returns `INVALID_INPUT`.

When an item matches existing text, Kipple keeps its ID, manual category settings, and any recorded creation time. New entries show `MCP` as the source app. In v2.3.1, if you removed the source app or creation time in the history details, registering the text again leaves those fields empty. Omitting `title` preserves the existing title. You can rename an item in its history details without changing the clipboard or the order of your history.

## Retries and results

A saved result can be reused for 24 hours after the original request was received. Within that window, retrying with the same `requestId` and payload returns the saved result with `replayed: true`. Kipple does not add the items, copy the text, or show the notes again. Reusing the ID with a different payload returns `REQUEST_ID_CONFLICT`.

After 24 hours, Kipple treats the same ID as a new request. It removes expired records the next time it writes a request record. Responses omit item text and titles.

Kipple accepts up to 60 registration requests in a rolling 60-second window across all clients. Retries count toward this limit and can return `RATE_LIMITED` while it is in effect.

Saving history and updating the macOS clipboard are separate operations. If copying fails after the items have been saved, the status is `clipboard_failed`. If Kipple cannot confirm the outcome of the clipboard write, it returns `clipboard_unknown`.

For each requested note, the item’s `desktopNote` result is `posted`, `failed`, or `unknown`. If the copy succeeds but a note fails to appear, the overall `status` is `desktop_note_failed`.

Turning off MCP stops pending operations. Kipple checks that the integration is still enabled just before writing. Items already saved remain in history.

## Local communication

The client communicates with the helper over standard input and output. The helper connects to Kipple through a Unix domain socket restricted to the current user (mode `0600`). Kipple checks the connecting user and opens no HTTP or TCP port. Local programs running as that user are trusted while MCP is enabled. There is no per-client authentication or revocation, and MCP clients cannot use the integration to read files.

Kipple does not generate or store connection tokens or access the Keychain for this integration. It writes only the submitted text to the clipboard and uses no tracking markers or internal signing keys. To recognize retries, Kipple stores a SHA-256 digest of the request alongside its result in the local database.
