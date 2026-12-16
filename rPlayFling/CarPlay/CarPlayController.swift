import CarPlay
import Combine
import UIKit

/// CarPlay UI.
///
/// With only the "CarPlay Driving Task" entitlement iOS never hands us a `CPWindow`
/// (that callback is reserved for Video / Navigation apps), so everything on the car
/// screen must be built from templates. The web browser and video playback stay on
/// the iPhone; the car screen works as a remote: pick a TV in "Cast", then tap a
/// channel to play it on that TV.
@MainActor
class CarPlayController: NSObject {
    let interfaceController: CPInterfaceController
    /// Only set when the app has a Video/Navigation entitlement.
    var carWindow: CPWindow?

    private var rootTemplate: CPTabBarTemplate?
    private var browserTab: CPListTemplate?
    private var castTab: CPListTemplate?
    private var channelsTab: CPListTemplate?
    private var settingsTab: CPListTemplate?
    private var disconnectItem: CPListItem?

    private var cancellables = Set<AnyCancellable>()
    private let castService = CastReceiverService.shared
    private let channelStore = ChannelStore.shared

    init(interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController
        super.init()
    }

    func start() {
        buildTabs()
        if let root = rootTemplate {
            interfaceController.setRootTemplate(root, animated: false, completion: nil)
        }
        castService.startDiscovery()
        observeData()
    }

    func stop() {
        cancellables.removeAll()
        carWindow = nil
    }

    // MARK: - Data observation

    private func observeData() {
        cancellables.removeAll()
        castService.$discoveredReceivers
            .combineLatest(castService.$connectedReceiver)
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _, _ in self?.refreshCastList() }
            .store(in: &cancellables)
        channelStore.$channels
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.refreshChannels() }
            .store(in: &cancellables)
    }

    // MARK: - Tabs

    private func buildTabs() {
        browserTab = buildBrowserTemplate()
        castTab = buildCastListTemplate()
        channelsTab = buildChannelsTemplate()
        settingsTab = buildSettingsTemplate()

        let tabs: [CPTemplate] = [browserTab, castTab, channelsTab, settingsTab].compactMap { $0 }
        rootTemplate = CPTabBarTemplate(templates: tabs)
        rootTemplate?.delegate = self
    }

    /// A CPTabBarTemplate only accepts list and grid templates here; anything else
    /// (such as CPInformationTemplate) throws as soon as CarPlay connects.
    private func buildBrowserTemplate() -> CPListTemplate {
        let open = CPListItem(text: "Mở trình duyệt", detailText: "Mở và xem trên iPhone", image: UIImage(systemName: "safari"))
        open.handler = { [weak self] _, completion in
            self?.openBrowser()
            completion()
        }
        let castHint = CPListItem(text: "Phát lên TV", detailText: "Chọn TV ở tab Cast, rồi chọn kênh ở Channels", image: UIImage(systemName: "play.tv"))
        castHint.handler = { _, completion in completion() }
        let template = CPListTemplate(title: "CarTube", sections: [CPListSection(items: [open, castHint])])
        template.tabTitle = "Browse"
        template.tabImage = UIImage(systemName: "globe")
        return template
    }

    private func buildCastListTemplate() -> CPListTemplate {
        let template = CPListTemplate(title: "Cast", sections: castSections())
        template.tabTitle = "Cast"
        template.tabImage = UIImage(systemName: "play.tv")
        template.emptyViewTitleVariants = ["Đang tìm thiết bị…"]
        template.emptyViewSubtitleVariants = ["Chromecast · AirPlay · DLNA cùng mạng Wi-Fi"]
        return template
    }

    private func buildChannelsTemplate() -> CPListTemplate {
        let template = CPListTemplate(title: "Channels", sections: channelSections())
        template.tabTitle = "Channels"
        template.tabImage = UIImage(systemName: "list.bullet")
        template.emptyViewTitleVariants = ["Chưa có kênh"]
        template.emptyViewSubtitleVariants = ["Thêm kênh hoặc playlist M3U trong app trên iPhone"]
        return template
    }

    private func buildSettingsTemplate() -> CPListTemplate {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let disconnect = CPListItem(text: "Ngắt kết nối TV", detailText: castService.connectedReceiver?.name)
        disconnect.handler = { [weak self] _, completion in
            self?.castService.disconnect()
            self?.showAlert("Đã ngắt kết nối TV")
            completion()
        }
        disconnectItem = disconnect
        let about = CPListItem(text: "Giới thiệu", detailText: "CarTube \(version)")
        about.handler = { _, completion in completion() }
        let template = CPListTemplate(title: "Settings", sections: [CPListSection(items: [disconnect, about])])
        template.tabTitle = "Settings"
        template.tabImage = UIImage(systemName: "gear")
        return template
    }

    // MARK: - Sections

    private func castSections() -> [CPListSection] {
        let connected = castService.connectedReceiver
        let limit = CPListTemplate.maximumItemCount
        let items = castService.discoveredReceivers.prefix(limit).map { receiver -> CPListItem in
            let isConnected = connected?.name == receiver.name && connected?.type == receiver.type
            let item = CPListItem(
                text: receiver.name,
                detailText: isConnected ? "Đã kết nối" : Self.label(for: receiver.type),
                image: UIImage(systemName: Self.symbol(for: receiver.type)),
                accessoryImage: isConnected ? UIImage(systemName: "checkmark.circle.fill") : nil,
                accessoryType: .none
            )
            item.handler = { [weak self] _, completion in
                self?.castService.connect(to: receiver)
                self?.showAlert("Đã kết nối \(receiver.name)", subtitle: "Chọn kênh ở tab Channels để phát")
                completion()
            }
            return item
        }
        return items.isEmpty ? [] : [CPListSection(items: Array(items))]
    }

    private func channelSections() -> [CPListSection] {
        let limit = CPListTemplate.maximumItemCount
        let items = channelStore.channels.prefix(limit).map { channel -> CPListItem in
            let item = CPListItem(text: channel.name, detailText: channel.group)
            item.handler = { [weak self] _, completion in
                self?.play(channel)
                completion()
            }
            return item
        }
        return items.isEmpty ? [] : [CPListSection(items: Array(items))]
    }

    func refreshCastList() {
        castTab?.updateSections(castSections())
        disconnectItem?.setDetailText(castService.connectedReceiver?.name)
    }

    private func refreshChannels() {
        channelsTab?.updateSections(channelSections())
    }

    // MARK: - Actions

    private func play(_ channel: Channel) {
        guard let url = URL(string: channel.url) else {
            showAlert("Link kênh không hợp lệ")
            return
        }
        guard let receiver = castService.connectedReceiver else {
            showAlert("Chưa chọn TV", subtitle: "Chọn thiết bị ở tab Cast trước")
            return
        }
        castService.castURL(url, title: channel.name)
        showAlert("Đang phát \(channel.name)", subtitle: "trên \(receiver.name)")
    }

    private func openBrowser() {
        if let carWindow {
            // Video/Navigation entitlement: we may draw on the car screen.
            carWindow.rootViewController = CarWebViewController()
            return
        }
        // Driving Task: the browser is not allowed on the car screen. Prepare a tab on the iPhone.
        BrowserTabManager.shared.addNewTab()
        showAlert("Mở CarTube trên iPhone", subtitle: "Vì an toàn, trình duyệt và video chỉ hiển thị trên iPhone")
    }

    private func showAlert(_ title: String, subtitle: String? = nil) {
        // CPAlertTemplate drops line breaks, so join with a visible separator.
        let text = subtitle.map { "\(title) – \($0)" } ?? title
        let ok = CPAlertAction(title: "OK", style: .default) { [weak self] _ in
            self?.interfaceController.dismissTemplate(animated: true, completion: nil)
        }
        let alert = CPAlertTemplate(titleVariants: [text, title], actions: [ok])
        if interfaceController.presentedTemplate != nil {
            interfaceController.dismissTemplate(animated: false) { [weak self] _, _ in
                self?.interfaceController.presentTemplate(alert, animated: true, completion: nil)
            }
        } else {
            interfaceController.presentTemplate(alert, animated: true, completion: nil)
        }
    }

    // MARK: - Helpers

    private static func label(for type: CastReceiver.CastReceiverType) -> String {
        switch type {
        case .chromecast: return "Chromecast"
        case .airplay: return "AirPlay"
        case .dlna: return "DLNA"
        case .fcast: return "FCast"
        }
    }

    private static func symbol(for type: CastReceiver.CastReceiverType) -> String {
        switch type {
        case .chromecast: return "tv"
        case .airplay: return "airplayvideo"
        case .dlna, .fcast: return "play.tv"
        }
    }
}

extension CarPlayController: CPTabBarTemplateDelegate {
    func tabBarTemplate(_ tabBarTemplate: CPTabBarTemplate, didSelect selectedTemplate: CPTemplate) {
        AppLogger.shared.log("Tab selected: \(selectedTemplate)")
    }
}
