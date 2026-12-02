import Foundation

enum CompanionDestination: String {
    case devices, files, link

    var url: URL { URL(string: "paperclip-companion://widget/\(rawValue)")! }

    init?(url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "paperclip-companion", parts.host == "widget",
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.query == nil, parts.fragment == nil else { return nil }
        self.init(rawValue: String(parts.path.dropFirst()))
        guard self.url == url else { return nil }
    }
}
