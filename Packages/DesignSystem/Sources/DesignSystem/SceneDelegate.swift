import Observation
import UIKit

@Observable
@MainActor public class SceneDelegate: NSObject, UIWindowSceneDelegate, Sendable {
  public var window: UIWindow?
  private weak var windowScene: UIWindowScene?

  public var windowWidth: CGFloat { windowSize.width }
  public var windowHeight: CGFloat { windowSize.height }

  private var windowSize: CGSize {
    if let window = window ?? windowScene?.keyWindow {
      return window.bounds.size
    }
    #if os(visionOS)
      return windowScene?.coordinateSpace.bounds.size ?? .zero
    #else
      return windowScene?.coordinateSpace.bounds.size ?? UIScreen.main.bounds.size
    #endif
  }

  public func scene(
    _ scene: UIScene,
    willConnectTo _: UISceneSession,
    options _: UIScene.ConnectionOptions
  ) {
    guard let windowScene = scene as? UIWindowScene else { return }
    self.windowScene = windowScene
    window = windowScene.keyWindow

    #if targetEnvironment(macCatalyst)
      if let titlebar = windowScene.titlebar {
        titlebar.titleVisibility = .hidden
        titlebar.toolbar = nil
      }
    #endif
  }
}
