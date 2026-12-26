import Foundation

/// What keeps an account from doing everything.
struct AccountProblem: Equatable {
    let text: String
    /// Whether a new token solves it.
    let canSignIn: Bool

    /// Nil if everything works, as far as anyone knows.
    @MainActor
    init?(_ account: HostAccount, in accounts: AccountStore, now: Date = .now) {
        let user = accounts.users[account.id]
        canSignIn = account.hasToken && account.keeper == .keychain
        if accounts.signedOut.contains(account.id) {
            text = switch account.keeper {
            case .gh: "gh is no longer signed in. Run “gh auth login” in a terminal."
            case .glab: "glab is no longer signed in. Run “glab auth login” in a terminal."
            case .keychain, .none: "The token no longer works"
            }
        } else if let scopes = user?.scopes, !scopes.contains(HostAccount.neededScope(of: account.kind)) {
            text = "The token cannot create repositories. It needs the right “\(HostAccount.neededScope(of: account.kind))”."
        } else if let expires = user?.expires, expires.timeIntervalSince(now) < 14 * 24 * 60 * 60 {
            text = "The token runs out on \(expires.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "en_US"))))"
        } else {
            return nil
        }
    }
}
