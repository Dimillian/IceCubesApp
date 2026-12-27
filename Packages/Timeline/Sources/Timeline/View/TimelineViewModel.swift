import Env
import Models
import NetworkClient
import Observation
import StatusKit
import SwiftUI

@MainActor
@Observable class TimelineViewModel {
  var scrollToId: String?
  var statusesState: StatusesState = .loading
  var timeline: TimelineFilter = .home {
    willSet {
      if timeline == .home,
        newValue != .resume,
        newValue != timeline
      {
        saveMarker()
      }
    }
    didSet {
      timelineTask?.cancel()
      if oldValue != timeline {
        datasource = TimelineDatasource(filterContext: timeline.filterContext)
        visibleStatuses = []
        scrollToId = nil
        canStreamEvents = true
        pendingStatusesObserver.pendingStatuses = []
        tag = nil
      }

      // Stop streaming when leaving streamable timeline
      if isStreamingTimeline && !canStreamTimeline(timeline) {
        isStreamingTimeline = false
      }

      timelineTask = Task {
        guard !Task.isCancelled else { return }
        await handleLatestOrResume(oldValue)

        guard !Task.isCancelled else { return }
        await fetchNewestStatuses(pullToRefresh: false)
        guard !Task.isCancelled else { return }
        switch timeline {
        case .hashtag(let tag, _):
          await fetchTag(id: tag)
        default:
          break
        }
      }
    }
  }

  private(set) var timelineTask: Task<Void, Never>?

  var tag: Tag?

  // Internal source of truth for a timeline.
  @ObservationIgnored
  private(set) var datasource = TimelineDatasource(filterContext: .home)
  private let statusFetcher: TimelineStatusFetching

  @ObservationIgnored
  private let cache = TimelineCache()

  private enum Constants {
    static let fullTimelineFetchLimit = 800
    static let fullTimelineFetchMaxPages = fullTimelineFetchLimit / 40
    static let initialPageLimit = 50
    static let nextPageLimit = 40
    static let emptyFilterAutoPageLimit = 3
  }

  private var isFullTimelineFetchEnabled: Bool {
    guard UserPreferences.shared.fullTimelineFetch else { return false }
    return true
  }

  private var isCacheEnabled: Bool {
    canFilterTimeline && timeline.supportNewestPagination && client?.isAuth == true
  }

  @ObservationIgnored
  private var visibleStatuses: [Status] = []

  private var canStreamEvents: Bool = true {
    didSet {
      if canStreamEvents {
        pendingStatusesObserver.isLoadingNewStatuses = false
      }
    }
  }

  @ObservationIgnored
  var canFilterTimeline: Bool = true

  var isStreamingTimeline: Bool = false {
    didSet {
      if isStreamingTimeline != oldValue {
        updateStreamWatcher()
      }
    }
  }

  var client: MastodonClient? {
    didSet {
      if oldValue != client {
        timelineTask?.cancel()
        datasource = TimelineDatasource(filterContext: timeline.filterContext)
      }
    }
  }

  var scrollToTopVisible: Bool = false

  var serverName: String {
    client?.server ?? "Error"
  }

  let pendingStatusesObserver: TimelineUnreadStatusesObserver = .init()
  var marker: Marker.Content?

  init(statusFetcher: TimelineStatusFetching = TimelineStatusFetcher()) {
    self.statusFetcher = statusFetcher
  }

  private func fetchTag(id: String) async {
    guard let client else { return }
    do {
      let tag: Tag = try await client.get(endpoint: Tags.tag(id: id))
      try Task.checkCancellation()
      withAnimation {
        self.tag = tag
      }
    } catch {}
  }

  func reset() async {
    await datasource.reset()
  }

  private func handleLatestOrResume(_ oldValue: TimelineFilter) async {
    if timeline == .latest || timeline == .resume {
      await clearCache(filter: oldValue)
      if timeline == .resume, let marker = await fetchMarker() {
        guard !Task.isCancelled else { return }
        self.marker = marker
      }
      guard !Task.isCancelled else { return }
      timeline = oldValue
    }
  }
}

// MARK: - Cache

extension TimelineViewModel {
  private func cache() async {
    if let client, isCacheEnabled {
      let filter = timeline.id
      let items = await datasource.getItems()
      await cache.set(items: items, client: client.id, filter: filter)
    }
  }

  private func getCachedItems() async -> [TimelineItem]? {
    if let client, isCacheEnabled {
      return await cache.getItems(for: client.id, filter: timeline.id)
    }
    return nil
  }

  private func clearCache(filter: TimelineFilter) async {
    if let client, isCacheEnabled {
      await cache.clearCache(for: client.id, filter: filter.id)
      await cache.setLatestSeenStatuses([], for: client, filter: filter.id)
    }
  }
}

// MARK: - StatusesFetcher

extension TimelineViewModel: GapLoadingFetcher {
  func pullToRefresh() async {
    timelineTask?.cancel()

    if !timeline.supportNewestPagination {
      await reset()
    }
    await fetchNewestStatuses(pullToRefresh: true)
  }

  func refreshTimeline() {
    timelineTask?.cancel()
    timelineTask = Task {
      await fetchNewestStatuses(pullToRefresh: false)
    }
  }

  func refreshTimelineContentFilter() async {
    timelineTask?.cancel()
    await updateStatusesState()
  }

  func fetchStatuses(from: Marker.Content) async throws {
    guard let client else { return }
    statusesState = .loading
    let statuses: [Status] = try await client.get(
      endpoint: timeline.endpoint(
        sinceId: nil,
        maxId: from.lastReadId,
        minId: nil,
        offset: 0,
        limit: 40))

    try Task.checkCancellation()
    await displayFirstPage(statuses, client: client)
    marker = nil
    await fetchNewestStatuses(pullToRefresh: false)
  }

  func fetchNewestStatuses(pullToRefresh: Bool) async {
    guard let client, !Task.isCancelled else { return }
    let source = datasource
    do {
      if let marker {
        try await fetchStatuses(from: marker)
      } else if let latest = await source.firstStatus {
        guard source === datasource, timeline.supportNewestPagination else { return }
        pendingStatusesObserver.isLoadingNewStatuses = !pullToRefresh
        try await fetchNewPagesFrom(latestStatus: latest.id, client: client)
      } else if source === datasource {
        try await fetchFirstPage(client: client)
      }
    } catch {
      let empty = await source.isEmpty
      guard source === datasource, !Task.isCancelled else { return }
      if empty {
        statusesState = .error(error: .noData)
      }
      canStreamEvents = true
    }
  }

  // Hydrate statuses in the Timeline when statuses are empty.
  private func fetchFirstPage(client: MastodonClient) async throws {
    pendingStatusesObserver.pendingStatuses = []

    let source = datasource
    let filter = timeline.id
    let cachedItems = await getCachedItems()
    guard source === datasource, !Task.isCancelled else { return }
    if let cachedItems, !cachedItems.isEmpty {
      await source.setItems(cachedItems)
      let items = await source.getFilteredItems()
      let latestSeenId = await cache.getLatestSeenStatus(for: client, filter: filter)?.first
      guard source === datasource, !Task.isCancelled else { return }
      scrollToId = latestSeenId
      statusesState = .displayWithGaps(items: items, nextPageState: .hasNextPage)
      await fetchNewestStatuses(pullToRefresh: false)
    } else {
      statusesState = .loading
      let statuses: [Status] = try await statusFetcher.fetchFirstPage(
        client: client,
        timeline: timeline)

      guard source === datasource, !Task.isCancelled else { return }
      await displayFirstPage(statuses, client: client)
      guard source === datasource, !Task.isCancelled else { return }
      let lastCount = await autoFetchNextPagesIfFilteredEmpty(
        lastFetchedCount: statuses.count,
        pageLimit: Constants.initialPageLimit)
      if source === datasource, lastCount != statuses.count {
        await updateStatusesStateWithAnimation()
        if source === datasource { await cache() }
      }
    }
  }

  // Fetch pages from the top most status of the timeline.
  private func fetchNewPagesFrom(latestStatus: String, client: MastodonClient) async throws {
    canStreamEvents = false
    let source = datasource
    defer {
      if source === datasource { canStreamEvents = true }
    }

    // First, fetch the absolute newest statuses (no ID parameters)
    let newestStatuses: [Status] = try await statusFetcher.fetchFirstPage(
      client: client,
      timeline: timeline)

    guard source === datasource, !Task.isCancelled, !newestStatuses.isEmpty else { return }

    let currentIds = Set(await datasource.get().map(\.id))
    let actuallyNewStatuses = newestStatuses.filter { status in
      !currentIds.contains(status.id) && status.id > latestStatus
    }

    guard source === datasource, !Task.isCancelled, !actuallyNewStatuses.isEmpty else { return }

    var statusesToInsert = actuallyNewStatuses

    if isFullTimelineFetchEnabled, statusesToInsert.count < Constants.fullTimelineFetchLimit {
      let additionalStatuses: [Status] = try await statusFetcher.fetchNewPages(
        client: client,
        timeline: timeline,
        minId: latestStatus,
        maxPages: Constants.fullTimelineFetchMaxPages)

      if !additionalStatuses.isEmpty {
        var knownIds = currentIds
        knownIds.formUnion(statusesToInsert.map(\.id))

        let filteredAdditional = additionalStatuses.filter { status in
          guard status.id > latestStatus else { return false }
          if knownIds.contains(status.id) {
            return false
          }
          knownIds.insert(status.id)
          return true
        }

        if !filteredAdditional.isEmpty {
          let remainingCapacity = max(0, Constants.fullTimelineFetchLimit - statusesToInsert.count)
          if remainingCapacity > 0 {
            statusesToInsert.append(contentsOf: filteredAdditional.prefix(remainingCapacity))
          }
        }
      }
    }

    guard source === datasource, !Task.isCancelled else { return }
    statusesToInsert.sort { $0.id > $1.id }

    if statusesToInsert.count > Constants.fullTimelineFetchLimit {
      statusesToInsert = Array(statusesToInsert.prefix(Constants.fullTimelineFetchLimit))
    }

    StatusDataControllerProvider.shared.updateDataControllers(
      for: statusesToInsert, client: client)

    // Pass the original count to determine if we need a gap
    await updateTimelineWithNewStatuses(
      statusesToInsert,
      latestStatus: latestStatus,
      fetchedCount: newestStatuses.count,
      shouldCreateGap: !isFullTimelineFetchEnabled
    )
  }

  private func updateTimelineWithNewStatuses(
    _ newStatuses: [Status], latestStatus: String, fetchedCount: Int, shouldCreateGap: Bool
  ) async {
    let source = datasource
    let topStatus = await source.firstFilteredStatus()
    guard source === datasource, !Task.isCancelled else { return }

    // Insert new statuses at the top
    await source.insert(contentOf: newStatuses, at: 0)

    // Only create a gap if:
    // 1. We fetched a full page (suggesting there might be more)
    // 2. AND we have a significant number of actually new statuses
    if shouldCreateGap,
      fetchedCount >= 40,
      newStatuses.count >= 40,
      let oldestNewStatus = newStatuses.last
    {
      // Create a gap to load statuses between the oldest new status and our previous top
      let gap = TimelineGap(sinceId: latestStatus, maxId: oldestNewStatus.id)
      // Insert the gap after all the new statuses
      await source.insertGap(gap, at: newStatuses.count)
    }

    if let lastVisible = visibleStatuses.last {
      await source.remove(after: lastVisible, safeOffset: 15)
    }
    let items = await source.getFilteredItems()
    guard source === datasource, !Task.isCancelled else { return }
    pendingStatusesObserver.pendingStatuses.insert(contentsOf: newStatuses.map(\.id), at: 0)

    if let topStatus = topStatus,
      visibleStatuses.contains(where: { $0.id == topStatus.id }),
      scrollToTopVisible
    {
      scrollToId = topStatus.id
      statusesState = .displayWithGaps(items: items, nextPageState: .hasNextPage)
    } else {
      withAnimation {
        statusesState = .displayWithGaps(items: items, nextPageState: .hasNextPage)
      }
    }
    await cache()
  }

  enum NextPageError: Error {
    case internalError
  }

  func fetchNextPage() async throws {
    let source = datasource
    let statuses = await source.get()
    guard source === datasource, let client, let lastId = statuses.last?.id else {
      throw NextPageError.internalError
    }
    let newStatuses: [Status] = try await statusFetcher.fetchNextPage(
      client: client,
      timeline: timeline,
      lastId: lastId,
      offset: statuses.count)

    guard source === datasource, !Task.isCancelled else { return }
    await source.append(contentOf: newStatuses)
    StatusDataControllerProvider.shared.updateDataControllers(for: newStatuses, client: client)

    let lastCount = await autoFetchNextPagesIfFilteredEmpty(
      lastFetchedCount: newStatuses.count,
      pageLimit: Constants.nextPageLimit)
    let items = await source.getFilteredItems()
    guard source === datasource, !Task.isCancelled else { return }
    statusesState = .displayWithGaps(
      items: items, nextPageState: lastCount < Constants.nextPageLimit ? .none : .hasNextPage)
    await cache()
  }

  func statusDidAppear(status: Status) {
    pendingStatusesObserver.removeStatus(status: status)
    visibleStatuses.insert(status, at: 0)

    if let client, timeline.supportNewestPagination {
      Task { [visibleStatuses, timeline] in
        await cache.setLatestSeenStatuses(visibleStatuses, for: client, filter: timeline.id)
      }
    }
  }

  func statusDidDisappear(status: Status) {
    visibleStatuses.removeAll(where: { $0.id == status.id })
  }

  func loadGap(gap: TimelineGap) async {
    guard let client else { return }
    let source = datasource

    // Update gap loading state
    await datasource.updateGapLoadingState(id: gap.id, isLoading: true)

    // Update UI to show loading state without causing jumps
    await updateStatusesState()

    do {
      // Fetch statuses within the gap
      let statuses: [Status] = try await client.get(
        endpoint: timeline.endpoint(
          sinceId: gap.sinceId.isEmpty ? nil : gap.sinceId,
          maxId: gap.maxId,
          minId: nil,
          offset: 0,
          limit: 50))

      guard source === datasource else { return }
      StatusDataControllerProvider.shared.updateDataControllers(for: statuses, client: client)

      // Get the original gap index before replacing
      let items = await datasource.getItems()
      let gapIndex = items.firstIndex(where: { item in
        if case .gap(let g) = item {
          return g.id == gap.id
        }
        return false
      })

      // Replace the gap with the fetched statuses
      await source.replaceGap(id: gap.id, with: statuses)
      guard source === datasource else { return }

      // If we fetched 40 or more statuses, there might be more older statuses
      // Lower threshold because some instances might not return exactly 50
      if statuses.count >= 40, let oldestLoadedStatus = statuses.last,
        let originalGapIndex = gapIndex
      {
        // Create a new gap from the original gap's sinceId to the oldest status we just loaded
        await createGapForOlderStatuses(
          sinceId: gap.sinceId.isEmpty ? nil : gap.sinceId,
          maxId: oldestLoadedStatus.id,
          at: originalGapIndex + statuses.count
        )
      }

      // Update the display
      await updateStatusesStateWithAnimation()
    } catch {
      guard source === datasource else { return }
      // If loading fails, reset the gap loading state
      await datasource.updateGapLoadingState(id: gap.id, isLoading: false)
      await refreshTimelineContentFilter()
    }
  }

  // MARK: - Helper Methods

  private func displayFirstPage(_ statuses: [Status], client: MastodonClient) async {
    let source = datasource
    StatusDataControllerProvider.shared.updateDataControllers(for: statuses, client: client)
    await source.set(statuses)
    let items = await source.getFilteredItems()
    guard source === datasource, !Task.isCancelled else { return }
    statusesState = .displayWithGaps(items: items, nextPageState: .hasNextPage)
    await cache()
  }

  private func updateStatusesState() async {
    let items = await datasource.getFilteredItems()
    statusesState = .displayWithGaps(items: items, nextPageState: .hasNextPage)
  }

  private func updateStatusesStateWithAnimation() async {
    let source = datasource
    let items = await source.getFilteredItems()
    guard source === datasource, !Task.isCancelled else { return }
    withAnimation {
      statusesState = .displayWithGaps(items: items, nextPageState: .hasNextPage)
    }
  }

  private func autoFetchNextPagesIfFilteredEmpty(
    lastFetchedCount: Int,
    pageLimit: Int
  ) async -> Int {
    let source = datasource
    guard lastFetchedCount >= pageLimit else { return lastFetchedCount }
    guard await datasource.getFilteredItems().isEmpty else { return lastFetchedCount }
    guard let client else { return lastFetchedCount }

    var pagesLoaded = 0
    var lastCount = lastFetchedCount

    while pagesLoaded < Constants.emptyFilterAutoPageLimit,
      lastCount >= Constants.nextPageLimit,
      await datasource.getFilteredItems().isEmpty
    {
      let statuses = await datasource.get()
      guard let lastId = statuses.last?.id else { break }
      let newStatuses: [Status]
      do {
        newStatuses = try await statusFetcher.fetchNextPage(
          client: client,
          timeline: timeline,
          lastId: lastId,
          offset: statuses.count)
      } catch {
        break
      }
      guard source === datasource, !Task.isCancelled, !newStatuses.isEmpty else { break }
      await datasource.append(contentOf: newStatuses)
      StatusDataControllerProvider.shared.updateDataControllers(for: newStatuses, client: client)
      lastCount = newStatuses.count
      pagesLoaded += 1
    }

    return lastCount
  }

  private func createGapForOlderStatuses(sinceId: String? = nil, maxId: String, at index: Int) async
  {
    guard !isFullTimelineFetchEnabled else { return }
    let gap = TimelineGap(sinceId: sinceId, maxId: maxId)
    await datasource.insertGap(gap, at: index)
  }
}

// MARK: - Marker handling

extension TimelineViewModel {
  func fetchMarker() async -> Marker.Content? {
    guard let client else {
      return nil
    }
    do {
      let data: Marker = try await client.get(endpoint: Markers.markers)
      return data.home
    } catch {
      return nil
    }
  }

  func saveMarker() {
    guard timeline == .home, let client else { return }
    Task { [timeline] in
      guard let id = await cache.getLatestSeenStatus(for: client, filter: timeline.id)?.first else {
        return
      }
      do {
        let _: Marker = try await client.post(endpoint: Markers.markHome(lastReadId: id))
      } catch {}
    }
  }
}

// MARK: - Stream management

extension TimelineViewModel {
  func canStreamTimeline(_ timeline: TimelineFilter) -> Bool {
    switch timeline {
    case .federated, .local:
      return true
    default:
      return false
    }
  }

  private func updateStreamWatcher() {
    guard let client, client.isAuth else { return }

    let watcher = StreamWatcher.shared
    var streams: [StreamWatcher.Stream] = []

    streams.append(.user)
    streams.append(.direct)

    // Add timeline-specific streams
    if isStreamingTimeline {
      switch timeline {
      case .federated:
        streams.append(.federated)
      case .local:
        streams.append(.local)
      default:
        break
      }
    }

    watcher.stopWatching()
    if !streams.isEmpty {
      watcher.watch(streams: streams)
    }
  }
}

// MARK: - Event handling

extension TimelineViewModel {
  func handleEvent(event: any StreamEvent) async {
    guard let client = client, canStreamEvents else { return }

    switch event {
    case let updateEvent as StreamEventUpdate:
      await handleUpdateEvent(updateEvent, client: client)
    case let deleteEvent as StreamEventDelete:
      await handleDeleteEvent(deleteEvent)
    case let statusUpdateEvent as StreamEventStatusUpdate:
      await handleStatusUpdateEvent(statusUpdateEvent, client: client)
    default:
      break
    }
  }

  private func handleUpdateEvent(_ event: StreamEventUpdate, client: MastodonClient) async {
    let shouldStream =
      switch timeline {
      case .home:
        UserPreferences.shared.streamHomeTimeline
      case .federated, .local:
        isStreamingTimeline
      default:
        false
      }

    guard shouldStream,
      await !datasource.contains(statusId: event.status.id),
      let topStatus = await datasource.get().first,
      topStatus.createdAt.asDate < event.status.createdAt.asDate
    else { return }

    pendingStatusesObserver.pendingStatuses.insert(event.status.id, at: 0)
    await datasource.insert(event.status, at: 0)
    await cache()
    StatusDataControllerProvider.shared.updateDataControllers(for: [event.status], client: client)
    await updateStatusesStateWithAnimation()
  }

  private func handleDeleteEvent(_ event: StreamEventDelete) async {
    if await datasource.remove(event.status) != nil {
      await cache()
      await updateStatusesStateWithAnimation()
    }
  }

  private func handleStatusUpdateEvent(_ event: StreamEventStatusUpdate, client: MastodonClient)
    async
  {
    guard let originalIndex = await datasource.indexOf(statusId: event.status.id) else { return }

    StatusDataControllerProvider.shared.updateDataControllers(for: [event.status], client: client)
    await datasource.replace(event.status, at: originalIndex)
    await cache()
    await updateStatusesStateWithAnimation()
  }
}
