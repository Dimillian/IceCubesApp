@testable import Env
import Models
import NetworkClient
import Testing

@MainActor
struct AccountSwitchingTests {
  private func client(_ token: String) -> MastodonClient {
    MastodonClient(
      server: "example.invalid",
      oauthToken: .init(accessToken: token, tokenType: "Bearer", scope: "read", createdAt: 1),
    )
  }

  @Test
  func `picker and active client share one verification`() async {
    var requests = 0
    let profiles = AccountProfiles { _ in
      requests += 1
      await Task.yield()
      return Account.placeholder()
    }

    async let row = profiles.profile(for: client("one"))
    async let selected = profiles.profile(for: client("one"))
    let (first, second) = await (row, selected)
    #expect(first != nil)
    #expect(first === second)
    #expect(await profiles.profile(for: client("one")) === first)
    #expect(requests == 1)

    profiles.remove(client("one"))
    #expect(profiles.cachedProfile(for: client("one")) == nil)
    #expect(await profiles.profile(for: client("one")) !== first)
    #expect(requests == 2)
  }

  @Test
  func `switching uses the selected profile synchronously and clears it on logout`() async {
    let profiles = AccountProfiles { _ in Account.placeholder() }
    let first = await profiles.profile(for: client("one"))
    let second = await profiles.profile(for: client("two"))
    #expect(first !== second)

    let current = CurrentAccount(profiles: profiles)
    current.setClient(client: client("one"))
    #expect(current.account === first)
    current.setClient(client: client("two"))
    #expect(current.account === second)
    #expect(!current.isLoadingAccount)
    current.setClient(client: client("unknown"))
    #expect(current.account == nil)
    #expect(current.isLoadingAccount)
    current.setClient(client: MastodonClient(server: "example.invalid"))
    #expect(current.account == nil)
    #expect(!current.isLoadingAccount)
  }

  @Test
  func `removing an account discards its pending verification`() async {
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (responses, respond) = AsyncStream<Account>.makeStream()
    let profiles = AccountProfiles { _ in
      signal.yield()
      for await account in responses { return account }
      throw CancellationError()
    }
    let request = Task { await profiles.profile(for: client("one")) }
    for await _ in started { break }
    profiles.remove(client("one"))
    respond.yield(.placeholder())
    #expect(await request.value == nil)
    #expect(profiles.cachedProfile(for: client("one")) == nil)
  }
}
