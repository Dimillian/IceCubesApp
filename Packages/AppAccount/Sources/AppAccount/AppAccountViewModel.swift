import Env
import Models
import NetworkClient
import Observation

@MainActor
@Observable public class AppAccountViewModel {
  var appAccount: AppAccount
  let client: MastodonClient
  let isCompact: Bool
  let isInSettings: Bool
  let showBadge: Bool

  var account: Account? {
    didSet {
      if let account {
        refreshAcct(account: account)
      }
    }
  }

  var acct: String {
    if let acct = appAccount.accountName {
      acct
    } else {
      "@\(account?.acct ?? "...")@\(appAccount.server)"
    }
  }

  public init(
    appAccount: AppAccount, isCompact: Bool = false, isInSettings: Bool = true,
    showBadge: Bool = false
  ) {
    self.appAccount = appAccount
    self.isCompact = isCompact
    self.isInSettings = isInSettings
    self.showBadge = showBadge
    client = .init(server: appAccount.server, oauthToken: appAccount.oauthToken)
    account = AccountProfiles.shared.cachedProfile(for: client)
  }

  func fetchAccount() async {
    let profile = await AccountProfiles.shared.profile(for: client)
    guard !Task.isCancelled else { return }
    account = profile
  }

  private func refreshAcct(account: Account) {
    do {
      if appAccount.accountName == nil {
        appAccount.accountName = "\(account.acct)@\(appAccount.server)"
        try appAccount.save()
      }
    } catch {}
  }
}
