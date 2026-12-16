import CarPlay
import UIKit

class CarPlaySceneDelegate: NSObject, CPTemplateApplicationSceneDelegate {
    var interfaceController: CPInterfaceController?
    private var carPlayController: CarPlayController?

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        self.interfaceController = interfaceController
        interfaceController.delegate = self
        carPlayController = CarPlayController(interfaceController: interfaceController)
        carPlayController?.start()
        _ = DrivingDetector.shared  // start location updates when CarPlay connects
        AppLogger.shared.log("CarPlay connected")
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnectInterfaceController interfaceController: CPInterfaceController
    ) {
        handleDisconnect()
    }

    // MARK: - CarPlay window for video
    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController,
        to window: CPWindow
    ) {
        // Only called for Video/Navigation entitlements; Driving Task uses the method above.
        self.interfaceController = interfaceController
        interfaceController.delegate = self
        carPlayController?.stop()
        carPlayController = CarPlayController(interfaceController: interfaceController)
        carPlayController?.carWindow = window
        carPlayController?.start()
        AppLogger.shared.log("CarPlay connected (window)")
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnect interfaceController: CPInterfaceController,
        from window: CPWindow
    ) {
        handleDisconnect()
    }

    private func handleDisconnect() {
        carPlayController?.stop()
        carPlayController = nil
        interfaceController = nil
        AppLogger.shared.log("CarPlay disconnected")
    }
}

extension CarPlaySceneDelegate: CPInterfaceControllerDelegate {
    func templateWillAppear(_ aTemplate: CPTemplate, animated: Bool) {}
    func templateDidAppear(_ aTemplate: CPTemplate, animated: Bool) {}
    func templateWillDisappear(_ aTemplate: CPTemplate, animated: Bool) {}
    func templateDidDisappear(_ aTemplate: CPTemplate, animated: Bool) {}
}
