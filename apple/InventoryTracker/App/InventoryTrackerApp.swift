import SwiftData
import SwiftUI
#if os(macOS)
import Sparkle
#endif

@main
struct InventoryTrackerApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(LaunchWindowGuard.self) private var launchWindowGuard
    private let updater = SPUStandardUpdaterController(
        startingUpdater: ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )
    #endif
    @State private var router = Router()
    private let store = Result { try InventoryStore.makeContainer() }

    private static func keepUp(_ context: ModelContext) async {
        AutoBackup.run(context: context)
        if let renumbered = try? OrderMerge.shortenDescriptionNumbers(in: context) {
            try? ProductNumbers.combineShared(involving: renumbered, in: context)
        }
        try? ProductNumbers.assign(in: context)
        while !Task.isCancelled {
            AutoBackup.run(context: context)
            await Reminders.reschedule(context: context)
            await ProductImages.downloadMissing(in: context)
            await VendorLogos.update(in: context)
            try? await Task.sleep(for: .seconds(60 * 60))
        }
    }

    var body: some Scene {
        WindowGroup {
            switch store {
            case .success(let container):
                AppShell()
                    .environment(router)
                    .modelContainer(container)
                    .preferredColorScheme(.light)
                    .tint(Theme.primary)
                    #if os(macOS)
                    .environment(\.checkForUpdates) { updater.checkForUpdates(nil) }
                    #endif
                    .task { await Self.keepUp(container.mainContext) }
                    #if DEBUG
                    .task { DebugLaunch.apply(context: container.mainContext, router: router) }
                    #endif
            case .failure(let error):
                EmptyState(
                    systemImage: "exclamationmark.triangle.fill",
                    title: "Couldn't open your inventory",
                    message: error.localizedDescription
                )
            }
        }
        #if os(macOS)
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.checkForUpdates(nil) }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { router.sheet = .data }
                    .keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                Button("New Item") { router.sheet = .item(nil) }
                    .keyboardShortcut("n")
                Button("New Order") { router.sheet = .purchase(nil, itemID: nil) }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Button("Record Usage") { router.sheet = .usage(nil, itemID: nil) }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
            }
            CommandMenu("Go") {
                ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, section in
                    Button(section.title) { router.show(section) }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
            }
        }
        #endif
    }
}
