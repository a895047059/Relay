import SwiftUI
import Sparkle
import Combine

enum UpdateMode:String,CaseIterable {
    case automatic = "自动更新"
    case notify = "仅提醒"
    case manual = "手动更新"

    init(checks:Bool,downloads:Bool) {
        self = !checks ? .manual : downloads ? .automatic:.notify
    }
    var explanation:String {
        switch self {
        case .automatic:return tr("Check daily and download in the background. Install when Relay quits.")
        case .notify:return tr("Check daily and notify me when an update is available.")
        case .manual:return tr("Contact the update server only when I click “Check for Updates”.")
        }
    }
}

@MainActor final class RelayUpdates:ObservableObject {
    static let shared=RelayUpdates()
    private let controller=SPUStandardUpdaterController(startingUpdater:false,updaterDelegate:nil,userDriverDelegate:nil)
    private var updater:SPUUpdater {controller.updater}
    @Published private(set) var ready=false
    @Published private(set) var mode=UpdateMode.manual
    private var observers=Set<AnyCancellable>()

    static var version:String {
        let bundle=Bundle.main
        let release=bundle.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? tr("Development build")
        let build=bundle.object(forInfoDictionaryKey:"CFBundleVersion") as? String
        return "Relay "+release+(build.map{" ("+$0+")"} ?? "")
    }

    func start() {
        guard Bundle.main.bundleURL.pathExtension=="app",observers.isEmpty else {return}
        controller.startUpdater()
        updater.publisher(for:\.canCheckForUpdates).assign(to:&$ready)
        updater.publisher(for:\.automaticallyChecksForUpdates)
            .combineLatest(updater.publisher(for:\.automaticallyDownloadsUpdates))
            .map { UpdateMode(checks:$0,downloads:$1) }
            .removeDuplicates().sink { [weak self] value in self?.mode=value }
            .store(in:&observers)
    }

    func setMode(_ value:UpdateMode) {
        if value == .manual {
            updater.automaticallyDownloadsUpdates=false
            updater.automaticallyChecksForUpdates=false
        } else {
            updater.automaticallyChecksForUpdates=true
            updater.automaticallyDownloadsUpdates=value == .automatic
        }
    }
    func check() {
        guard updater.canCheckForUpdates else {return}
        controller.checkForUpdates(nil)
    }
}

struct UpdatePreferences:View {
    @ObservedObject var updates=RelayUpdates.shared
    @Environment(\.chrome) private var chrome
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text(tr("Software Update")).fontWeight(.medium)
                Spacer()
                Button(tr("Check for Updates…")){
                    dismiss()
                    DispatchQueue.main.async {updates.check()}
                }.disabled(!updates.ready)
            }
            Picker(tr("Update mode"),selection:Binding(get:{updates.mode},set:{updates.setMode($0)})) {
                ForEach(UpdateMode.allCases,id:\.self) {mode in Text(mode.localizedName).tag(mode)}
            }.labelsHidden().pickerStyle(.menu)
            Text(updates.mode.explanation+tr(" Relay reconnects ZMX and tmux sessions after updates. Reopen local terminals and direct SSH connections manually.")).font(.callout).foregroundStyle(chrome.quiet).fixedSize(horizontal:false,vertical:true)
        }
    }
}
