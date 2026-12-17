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
        case .automatic:return "每天检查并在后台下载，退出 Relay 时安装。"
        case .notify:return "每天检查，发现新版本时提醒你安装。"
        case .manual:return "仅在点击“检查更新”时连接更新服务器。"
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
        let release=bundle.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "开发版"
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
                Text("软件更新").fontWeight(.medium)
                Spacer()
                Button("检查更新…"){
                    dismiss()
                    DispatchQueue.main.async {updates.check()}
                }.disabled(!updates.ready)
            }
            Picker("更新方式",selection:Binding(get:{updates.mode},set:{updates.setMode($0)})) {
                ForEach(UpdateMode.allCases,id:\.self) {mode in Text(mode.rawValue).tag(mode)}
            }.labelsHidden().pickerStyle(.segmented)
            Text(updates.mode.explanation+" 更新后自动接回 ZMX 和 tmux 会话，本地终端和普通 SSH 需重新打开。").font(.callout).foregroundStyle(chrome.quiet).fixedSize(horizontal:false,vertical:true)
        }
    }
}
