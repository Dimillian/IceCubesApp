import Foundation
import Testing

@testable import Models

@Test
func testStatusDecodesSourceText() throws {
  // GoToSocial exposes the Markdown source of a status in `text` and its
  // format in `content_type`.
  let json = """
    {
      "id": "01MAJ540WH8VBT251SBRZVKSEQ",
      "created_at": "2026-12-23T19:12:48.021Z",
      "content": "<p>Testing <strong>bold</strong></p>",
      "text": "Testing **bold**\\n",
      "content_type": "text/markdown",
      "account": {
        "id": "01Q5FRGVMA0HYVEFQ2FXT0FN3K",
        "username": "juergen",
        "acct": "juergen",
        "avatar": "https://hi.jyrgi.de/avatar.jpeg",
        "header": "https://hi.jyrgi.de/header.jpeg",
        "note": "",
        "created_at": "2026-11-08T17:21:54.000Z",
        "fields": [],
        "locked": true,
        "emojis": [],
        "bot": false
      },
      "media_attachments": [],
      "mentions": [],
      "replies_count": 0,
      "reblogs_count": 0,
      "favourites_count": 0,
      "emojis": [],
      "visibility": "direct",
      "spoiler_text": "",
      "sensitive": false,
      "tags": []
    }
    """

  let decoder = JSONDecoder()
  decoder.keyDecodingStrategy = .convertFromSnakeCase
  let status = try decoder.decode(Status.self, from: Data(json.utf8))

  #expect("Testing **bold**\n" == status.text)
  #expect("text/markdown" == status.contentType)
}

@Test
func testStatusDecodesWithoutSourceText() throws {
  // Servers that don't provide a source text (e.g. Mastodon) must still decode.
  let json = """
    {
      "id": "1",
      "created_at": "2026-12-23T19:12:48.021Z",
      "content": "<p>Plain status</p>",
      "account": {
        "id": "2",
        "username": "juergen",
        "acct": "juergen",
        "avatar": "https://hi.jyrgi.de/avatar.jpeg",
        "header": "https://hi.jyrgi.de/header.jpeg",
        "note": "",
        "created_at": "2026-11-08T17:21:54.000Z",
        "fields": [],
        "locked": true,
        "emojis": [],
        "bot": false
      },
      "media_attachments": [],
      "mentions": [],
      "replies_count": 0,
      "reblogs_count": 0,
      "favourites_count": 0,
      "emojis": [],
      "visibility": "public",
      "spoiler_text": "",
      "sensitive": false,
      "tags": []
    }
    """

  let decoder = JSONDecoder()
  decoder.keyDecodingStrategy = .convertFromSnakeCase
  let status = try decoder.decode(Status.self, from: Data(json.utf8))

  #expect(nil == status.text)
  #expect(nil == status.contentType)
}
