import SwiftUI
import UIKit
import UserNotifications

@MainActor
final class FamiljenAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = FamiljenNotificationRouter.shared
        return true
    }
}

@main
struct FamiljenApp: App {
    @UIApplicationDelegateAdaptor(FamiljenAppDelegate.self) private var appDelegate
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.light)
        }
    }
}
