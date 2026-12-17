import Foundation
import Models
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
