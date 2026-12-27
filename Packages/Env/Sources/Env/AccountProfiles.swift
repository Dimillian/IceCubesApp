import Models
import NetworkClient

/// The account picker and the selected account often need the same profile at the same time.
@MainActor
public final class AccountProfiles {
  public static let shared = AccountProfiles()

  private var profiles: [MastodonClient: (account: Account, expires: ContinuousClock.Instant)] = [:]
  private var requests: [MastodonClient: Task<Account?, Never>] = [:]
  private let fetch: (MastodonClient) async throws -> Account

  init(fetch: @escaping (MastodonClient) async throws -> Account = {
    try await $0.get(endpoint: Accounts.verifyCredentials)
  }) {
    self.fetch = fetch
  }

  public func cachedProfile(for client: MastodonClient) -> Account? {
    profiles[client]?.account
  }

  public func profile(for client: MastodonClient) async -> Account? {
    guard client.isAuth else { return nil }
    if let cached = profiles[client], cached.expires > .now {
      return cached.account
    }
    if let request = requests[client] {
      return await request.value
    }

    // Dismissing a row should not cancel the request the newly selected account is awaiting.
    let request = Task<Account?, Never> {
      let account = try? await fetch(client)
      guard !Task.isCancelled else { return nil }
      requests[client] = nil
      if let account {
        profiles[client] = (account, .now + .seconds(60))
      }
      return profiles[client]?.account
    }
    requests[client] = request
    return await request.value
  }

  public func remove(_ client: MastodonClient) {
    requests.removeValue(forKey: client)?.cancel()
    profiles[client] = nil
  }
}
