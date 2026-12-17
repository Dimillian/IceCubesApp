@testable import Env
import Models
import NetworkClient
import Testing

@Test
@MainActor
func refreshingStatusControllersDoesNotRetainPosts() {
  let provider = StatusDataControllerProvider()
  let client = MastodonClient(server: "example.com")
  weak var post: Status?
  do {
    let status = Status.placeholder()
    post = status
    provider.updateDataControllers(for: [status], client: client)
    let controller = provider.dataController(for: status, client: client)
    controller.favoritesCount = 0

    provider.updateDataControllers(for: [status], client: client)

    #expect(controller.favoritesCount == status.favouritesCount)
    #expect(provider.dataController(for: status, client: client) === controller)
  }
  #expect(post == nil)
}
