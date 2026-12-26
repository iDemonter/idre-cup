import SafariServices
import SwiftUI

/// Адрес для `SafariPage`: меню ресторана или бронирование. Приходит с сервера, поэтому проверяется:
/// кроме http и https, SFSafariViewController ничего не принимает и роняет приложение.
struct WebPage: Identifiable {
    let id = UUID()
    let url: URL

    init?(_ address: String?) {
        guard let address, let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        self.url = url
    }
}

/// Страница, PDF или картинка из интернета, не выходя из приложения. Нет связи — Safari скажет об этом сам.
struct SafariPage: UIViewControllerRepresentable {
    let page: WebPage

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: page.url)
        controller.dismissButtonStyle = .close
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

extension View {
    /// Открывает страницу листом поверх экрана.
    func webPage(_ page: Binding<WebPage?>) -> some View {
        sheet(item: page) { page in
            SafariPage(page: page)
                .ignoresSafeArea()
                .preferredColorScheme(.dark)
        }
    }
}
