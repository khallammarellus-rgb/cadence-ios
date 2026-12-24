import MessageUI
import Messages
import UIKit

/// Presents Messages from the key window. Friends is already a sheet.
final class CadenceMessageInvitePresenter: NSObject, MFMessageComposeViewControllerDelegate {
    static let shared = CadenceMessageInvitePresenter()

    static var canSend: Bool {
        MFMessageComposeViewController.canSendText()
    }

    private var onFinish: ((Bool) -> Void)?

    @MainActor
    func present(body: String, code: String, fromName: String, onFinish: @escaping (Bool) -> Void) {
        self.onFinish = onFinish
        guard Self.canSend, let host = Self.topViewController() else {
            onFinish(false)
            return
        }
        let controller = MFMessageComposeViewController()
        controller.body = body
        controller.messageComposeDelegate = self

        let card = CadenceInviteCard.image(code: code, fromName: fromName)
        if let data = card.jpegData(compressionQuality: 0.88) {
            controller.addAttachmentData(data, typeIdentifier: "public.jpeg", filename: "cadence-invite.jpg")
        }

        let layout = MSMessageTemplateLayout()
        layout.image = card
        layout.caption = "Join me on Cadence"
        layout.subcaption = "Code \(code)"
        layout.imageTitle = "Cadence"
        let message = MSMessage()
        message.layout = layout
        message.url = URL(string: "cadence://friend/\(code)")
        message.summaryText = "Join me on Cadence. Code \(code)"
        controller.message = message

        host.present(controller, animated: true)
    }

    nonisolated func messageComposeViewController(
        _ controller: MFMessageComposeViewController,
        didFinishWith result: MessageComposeResult
    ) {
        Task { @MainActor in
            self.finish(controller, result: result)
        }
    }

    @MainActor
    private func finish(_ controller: MFMessageComposeViewController, result: MessageComposeResult) {
        controller.dismiss(animated: true)
        onFinish?(result == .sent)
        onFinish = nil
    }

    @MainActor
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.flatMap(\.windows).first
        guard var top = window?.rootViewController else { return nil }
        while let presented = top.presentedViewController {
            top = presented
        }
        return top
    }
}
