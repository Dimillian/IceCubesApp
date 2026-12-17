import Combine
import Foundation
import Models
import NetworkClient
import Observation

@MainActor
@Observable public class CurrentAccount {
  private let profiles: AccountProfiles
  @ObservationIgnored private var refreshTask: Task<Void, Never>?

  public private(set) var account: Account?
  public private(set) var lists: [List] = []
  public private(set) var tags: [Tag] = []
  public private(set) var followRequests: [Account] = []
  public private(set) var isUpdating: Bool = false
  public private(set) var updatingFollowRequestAccountIds = Set<String>()
  public private(set) var isLoadingAccount: Bool = false

  private var client: MastodonClient?

  public static let shared = CurrentAccount()

  public var sortedLists: [List] {
    lists.sorted { $0.title.lowercased() < $1.title.lowercased() }
  }

  public var sortedTags: [Tag] {
    tags.sorted { $0.name.lowercased() < $1.name.lowercased() }
  }

  init(profiles: AccountProfiles = .shared) {
    self.profiles = profiles
  }

  public func setClient(client: MastodonClient) {
    guard self.client !== client else { return }
    refreshTask?.cancel()
    self.client = client
    account = profiles.cachedProfile(for: client)
    isLoadingAccount = client.isAuth && account == nil
    lists = []
    tags = []
    followRequests = []
    updatingFollowRequestAccountIds.removeAll()
    guard client.isAuth else { return }
    refreshTask = Task(priority: .userInitiated) {
      guard !Task.isCancelled else { return }
      await fetchUserData()
    }
  }

  private func fetchUserData() async {
    await withTaskGroup(of: Void.self) { group in
      group.addTask { await self.fetchCurrentAccount() }
      group.addTask { await self.fetchConnections() }
      group.addTask { await self.fetchLists() }
      group.addTask { await self.fetchFollowedTags() }
      group.addTask { await self.fetchFollowerRequests() }
    }
  }

  public func fetchConnections() async {
    guard let client, !Task.isCancelled else { return }
    do {
      let connections: [String] = try await client.get(endpoint: Instances.peers)
      client.addConnections(connections)
    } catch {}
  }

  public func fetchCurrentAccount() async {
    guard let client, client.isAuth, !Task.isCancelled else { return }
    let profile = await profiles.profile(for: client)
    guard self.client === client, !Task.isCancelled else { return }
    account = profile
    isLoadingAccount = false
  }

  public func fetchLists() async {
    guard let client, client.isAuth, !Task.isCancelled else { return }
    let result: [List]? = try? await client.get(endpoint: Lists.lists)
    guard self.client === client, !Task.isCancelled else { return }
    lists = result ?? []
  }

  public func fetchFollowedTags() async {
    guard let client, client.isAuth, !Task.isCancelled else { return }
    let result: [Tag]? = try? await client.get(endpoint: Accounts.followedTags)
    guard self.client === client, !Task.isCancelled else { return }
    tags = result ?? []
  }

  public func deleteList(_ list: Models.List) async {
    guard let client else { return }
    lists.removeAll(where: { $0.id == list.id })
    let response = try? await client.delete(endpoint: Lists.list(id: list.id))
    if self.client === client, response?.statusCode != 200 {
      lists.append(list)
    }
  }

  public func followTag(id: String) async -> Tag? {
    guard let client else { return nil }
    do {
      let tag: Tag = try await client.post(endpoint: Tags.follow(id: id))
      guard self.client === client else { return nil }
      tags.append(tag)
      return tag
    } catch {
      return nil
    }
  }

  public func unfollowTag(id: String) async -> Tag? {
    guard let client else { return nil }
    do {
      let tag: Tag = try await client.post(endpoint: Tags.unfollow(id: id))
      guard self.client === client else { return nil }
      tags.removeAll { $0.id == tag.id }
      return tag
    } catch {
      return nil
    }
  }

  public func fetchFollowerRequests() async {
    guard let client, client.isAuth, !Task.isCancelled else { return }
    let result: [Account]? = try? await client.get(endpoint: FollowRequests.list)
    guard self.client === client, !Task.isCancelled else { return }
    followRequests = result ?? []
  }

  public func acceptFollowerRequest(id: String) async {
    guard let client else { return }
    do {
      updatingFollowRequestAccountIds.insert(id)
      defer {
        if self.client === client { updatingFollowRequestAccountIds.remove(id) }
      }
      _ = try await client.post(endpoint: FollowRequests.accept(id: id))
      guard self.client === client else { return }
      await fetchFollowerRequests()
    } catch {}
  }

  public func rejectFollowerRequest(id: String) async {
    guard let client else { return }
    do {
      updatingFollowRequestAccountIds.insert(id)
      defer {
        if self.client === client { updatingFollowRequestAccountIds.remove(id) }
      }
      _ = try await client.post(endpoint: FollowRequests.reject(id: id))
      guard self.client === client else { return }
      await fetchFollowerRequests()
    } catch {}
  }
}
