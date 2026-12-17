import Foundation
import Models
import NetworkClient
import Testing
@testable import Timeline

@Test
func replacingCachedTimelineRestoresOnlyTheLatestSnapshot() async {
  let cache = TimelineCache()
  let client = UUID().uuidString
  let first = makeStatus(id: "1", hidden: false)
  let second = makeStatus(id: "2", hidden: false)
  let gap = TimelineGap(sinceId: first.id, maxId: second.id)

  await cache.set(items: [.status(first)], client: client, filter: "Home")
  await cache.set(items: [.status(second), .gap(gap)], client: client, filter: "Home")

  let restored = await cache.getItems(for: client, filter: "Home")
  #expect(restored?.map(\.id) == [second.id, gap.id])
  await cache.clearCache(for: client)
}

@Test
func scrollPositionReadsOldArraysAndStoresOnlyTheNewestVisibleID() async {
  let cache = TimelineCache()
  let client = MastodonClient(server: UUID().uuidString)
  let key = "timeline-last-seen-\(client.id)"
  UserDefaults.standard.set(["saved", "older"], forKey: key)
  defer { UserDefaults.standard.removeObject(forKey: key) }
  #expect(await cache.getLatestSeenStatus(for: client, filter: "Home") == "saved")

  let first = Status.placeholder()
  let latest = Status.placeholder()
  await cache.setLatestSeenStatuses([latest, first], for: client, filter: "Home")
  #expect(UserDefaults.standard.stringArray(forKey: key) == [latest.id])
  await cache.setLatestSeenStatuses([], for: client, filter: "Home")
  #expect(await cache.getLatestSeenStatus(for: client, filter: "Home") == nil)
}
