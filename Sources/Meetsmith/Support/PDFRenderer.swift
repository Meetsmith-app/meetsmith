import AppKit
import MeetsmithCore
import WebKit

/// Prints the meeting HTML to an A4 PDF with WebKit, off screen. WebKit lays out Hebrew, tables and mixed text itself.
@MainActor final class PDFRenderer: NSObject {
    enum Failure: LocalizedError {
        case notLoaded, notWritten
        var errorDescription: String? {
            switch self {
            case .notLoaded: tr("The document didn't load for printing. Try again.", "המסמך לא נטען להדפסה. נסה שוב.")
            case .notWritten: tr("The PDF wasn't written. Try saving it somewhere else.", "קובץ ה-PDF לא נכתב. נסה לשמור במקום אחר.")
            }
        }
    }

    /// A4 at 72 points per inch, with margins of about 14 mm.
    static let paper = NSSize(width: 595.28, height: 841.89)
    static let margin: CGFloat = 40

    private let webView: WKWebView
    private let window: NSWindow
    private var printed: CheckedContinuation<Bool, Never>?

    static func write(html: String, to url: URL) async throws {
        let renderer = PDFRenderer()
        defer { renderer.window.orderOut(nil) }
        try await renderer.load(html)
        DiagnosticLog.shared.write("document page loaded, printing")
        try? FileManager.default.removeItem(at: url)
        let printed = await renderer.print(to: url)
        DiagnosticLog.shared.write("document print done ok=\(printed) file=\(Self.isPDF(url))")
        if printed, Self.isPDF(url) { return }
        // Printing failed: one long page is still a readable document.
        let data = try await renderer.webView.pdf(configuration: WKPDFConfiguration())
        try data.write(to: url, options: .atomic)
        DiagnosticLog.shared.write("document saved as one long page, \(data.count) bytes")
        guard Self.isPDF(url) else { throw Failure.notWritten }
    }

    private static func isPDF(_ url: URL) -> Bool {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
        return (size ?? 0) > 0
    }

    private override init() {
        let frame = NSRect(x: 0, y: 0, width: Self.paper.width - 2 * Self.margin, height: Self.paper.height)
        webView = WKWebView(frame: frame, configuration: WKWebViewConfiguration())
        window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.contentView = webView
        // Off screen and invisible, but on screen as far as WebKit knows, so that it draws the page.
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.orderFrontRegardless()
    }

    private func load(_ html: String) async throws {
        webView.loadHTMLString(html, baseURL: nil)
        // Ten seconds for the page and its fonts.
        var state = ""
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(100))
            guard !webView.isLoading else { continue }
            state = (try? await webView.evaluateJavaScript("document.readyState + '|' + document.fonts.status") as? String) ?? state
            if state == "complete|loaded" { return }
        }
        // Fonts still loading after ten seconds is not a reason to give up on a page that is there.
        if state.hasPrefix("complete") { return }
        DiagnosticLog.shared.write("document page did not load, state=\(state) loading=\(webView.isLoading)")
        throw Failure.notLoaded
    }

    private func print(to url: URL) async -> Bool {
        let info = NSPrintInfo(dictionary: [.jobSavingURL: url])
        info.jobDisposition = .save
        info.paperSize = Self.paper
        info.topMargin = Self.margin; info.bottomMargin = Self.margin
        info.leftMargin = Self.margin; info.rightMargin = Self.margin
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        let operation = webView.printOperation(with: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.view?.frame = webView.bounds
        return await withCheckedContinuation { continuation in
            printed = continuation
            operation.runModal(for: window, delegate: self, didRun: #selector(printDidRun(_:success:contextInfo:)), contextInfo: nil)
            // If the print never reports back, the long-page fallback takes over after a minute.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(60))
                guard let self, self.printed != nil else { return }
                DiagnosticLog.shared.write("document print timed out")
                self.finish(false)
            }
        }
    }

    private func finish(_ success: Bool) {
        printed?.resume(returning: success)
        printed = nil
    }

    @objc private func printDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) { finish(success) }
}
