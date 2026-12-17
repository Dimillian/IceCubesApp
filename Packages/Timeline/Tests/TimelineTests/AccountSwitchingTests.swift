import Foundation
import Models
import Testing
@testable import Timeline

@Test
func `switching timelines preserves account boundaries and resets loading gaps`() async {
  let first = UUID().uuidString
  let second = UUID().uuidString
  let status = Status.placeholder()
  var gap = TimelineGap(sinceId: nil, maxId: status.id)
  gap.isLoading = true
  let other = Status.placeholder()
  await TimelineCache().set(items: [.status(status), .gap(gap)], client: first, filter: "Home")
  await TimelineCache().set(items: [.status(other)], client: second, filter: "Home")

  // A new timeline view gets its own cache instance.
  let restored = await TimelineCache().getItems(for: first, filter: "Home")
  gap.isLoading = false
  #expect(restored == [.status(status), .gap(gap)])
  #expect(await TimelineCache().getItems(for: first, filter: "Local") == nil)
  #expect(await TimelineCache().getItems(for: second, filter: "Home") == [.status(other)])

  await TimelineCache().clearCache(for: first)
  #expect(await TimelineCache().getItems(for: first, filter: "Home") == nil)
  await TimelineCache().clearCache(for: second)
}

@Test
func `switching filters honors replacements and clears`() async {
  let client = UUID().uuidString
  let home = Status.placeholder()
  let local = Status.placeholder()
  let replacement = Status.placeholder()
  let cache = TimelineCache()
  await cache.set(items: [.status(home)], client: client, filter: "Home")
  await cache.set(items: [.status(local)], client: client, filter: "Local")
  #expect(await TimelineCache().getItems(for: client, filter: "Home") == [.status(home)])
  await cache.set(items: [.status(replacement)], client: client, filter: "Home")
  #expect(await TimelineCache().getItems(for: client, filter: "Home") == [.status(replacement)])
  await cache.clearCache(for: client, filter: "Home")
  #expect(await TimelineCache().getItems(for: client, filter: "Home") == nil)
  #expect(await TimelineCache().getItems(for: client, filter: "Local") == [.status(local)])
  await cache.clearCache(for: client)
}
