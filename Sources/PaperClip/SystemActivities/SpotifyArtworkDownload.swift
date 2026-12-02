import Foundation
import ImageIO

enum SpotifyArtworkDownload {
    private static let maximumBytes = 4 * 1024 * 1024
    private static let maximumDimension = 4096
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        return URLSession(configuration: configuration)
    }()

    static func validURL(_ value: String) -> URL? {
        guard let url = URL(string: value), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let host = url.host?.lowercased(),
              host.hasSuffix(".scdn.co") || host.hasSuffix(".spotifycdn.com") else { return nil }
        return url
    }

    static func fetch(_ url: URL, using session: URLSession = session) async -> Data? {
        guard validURL(url.absoluteString) == url else { return nil }
        do {
            let (bytes, response) = try await session.bytes(for: URLRequest(url: url), delegate: RedirectPolicy())
            defer { bytes.task.cancel() }
            guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
                  let mimeType = response.mimeType, mimeType.hasPrefix("image/"),
                  response.expectedContentLength <= Int64(maximumBytes) else { return nil }

            var data = Data()
            data.reserveCapacity(max(0, Int(response.expectedContentLength)))
            for try await byte in bytes {
                guard !Task.isCancelled, data.count < maximumBytes else { return nil }
                data.append(byte)
            }

            guard let image = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceGetCount(image) > 0, CGImageSourceGetStatus(image) == .statusComplete,
                  let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  (1...maximumDimension).contains(width), (1...maximumDimension).contains(height) else { return nil }
            return data
        } catch {
            return nil
        }
    }

    private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            guard let url = request.url, SpotifyArtworkDownload.validURL(url.absoluteString) == url else {
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }
    }
}
