import Models
import NetworkClient

@testable import Timeline

actor MockTimelineStatusFetcher: TimelineStatusFetching {
  private let firstPage: [Status]
  private let nextPages: [[Status]]
  private var nextPageCalls: Int = 0

  private let loadFirstPage: (@Sendable (TimelineFilter) async -> [Status])?

  init(
    firstPage: [Status], nextPages: [[Status]],
    loadFirstPage: (@Sendable (TimelineFilter) async -> [Status])? = nil
  ) {
    self.loadFirstPage = loadFirstPage
    self.firstPage = firstPage
    self.nextPages = nextPages
  }

  func fetchFirstPage(client: MastodonClient?, timeline: TimelineFilter) async throws -> [Status] {
    await loadFirstPage?(timeline) ?? firstPage
  }

  func fetchNewPages(
    client: MastodonClient?,
    timeline: TimelineFilter,
    minId: String,
    maxPages: Int
  ) async throws -> [Status] {
    []
  }

  func fetchNextPage(
    client: MastodonClient?,
    timeline: TimelineFilter,
    lastId: String,
    offset: Int
  ) async throws -> [Status] {
    defer { nextPageCalls += 1 }
    guard nextPageCalls < nextPages.count else { return [] }
    return nextPages[nextPageCalls]
  }

  func nextPageCallCount() -> Int {
    nextPageCalls
  }
}
