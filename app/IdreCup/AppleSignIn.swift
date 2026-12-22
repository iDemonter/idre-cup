import AuthenticationServices
import UIKit

/// Окно «Войти через Apple». Отдаёт identityToken, который проверяет сервер (server/API.md, «Вход через Apple»).
/// Ни почта, ни имя у Apple не запрашиваются: серверу нужен только постоянный идентификатор человека.
final class AppleSignIn: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    enum Outcome {
        case token(String)
        /// Человек закрыл окно сам: это не ошибка.
        case cancelled
        case failed(String)
    }

    private var continuation: CheckedContinuation<Outcome, Never>?
    /// Контроллер живёт, пока открыто окно.
    private var controller: ASAuthorizationController?

    /// `requestNonce` выдаёт сервер: Apple вернёт его внутри токена, и чужой или старый токен не пройдёт.
    @MainActor
    func authorize(requestNonce: String) async -> Outcome {
        // Второе окно поверх первого не открываем.
        guard continuation == nil else { return .cancelled }
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = []
        request.nonce = requestNonce
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        self.controller = controller
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            controller.performRequests()
        }
    }

    private func finish(_ outcome: Outcome) {
        DispatchQueue.main.async {
            self.continuation?.resume(returning: outcome)
            self.continuation = nil
            self.controller = nil
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard
            let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
            let data = credential.identityToken,
            let token = String(data: data, encoding: .utf8)
        else {
            finish(.failed("Apple не подтвердил вход. Попробуйте ещё раз."))
            return
        }
        finish(.token(token))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        if let failure = error as? ASAuthorizationError, failure.code == .canceled {
            finish(.cancelled)
        } else {
            // Код ошибки в тексте: по нему отличают телефон без Apple ID от сборки без нужного права.
            let code = (error as NSError).code
            finish(.failed("Не получилось войти через Apple (код \(code)). Проверьте, что на телефоне выполнен вход в Apple ID, и попробуйте ещё раз."))
        }
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
    }
}
