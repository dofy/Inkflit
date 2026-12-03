import Cocoa
import ImageIO
import UniformTypeIdentifiers

struct NoteAttachment {
    let filename: String
    let key: String
    let name: String
    let isImage: Bool

    var path: String { key + "/" + filename }
    var message: [String: Any] { ["path": path, "name": name, "image": isImage] }
}

enum NoteAttachments {
    static let maxImageBytes = 25 * 1024 * 1024
    private static let files = FileManager.default
    private static let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
    private static let referencePattern =
        #"(!?)\[((?:\\[\x{005B}\x{005D}\x{005C}]|[^\r\n\x{005B}\x{005D}\x{005C}])+)\]\(\.\./attachments/([A-Za-z0-9_-]+/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}(?:\.[a-z0-9]{1,16})?)\)"#
    private static let referenceRegex = try! NSRegularExpression(pattern: referencePattern)

    struct Reference {
        let range: NSRange
        let pathRange: NSRange
        let path: String
        let name: String
        let isImage: Bool
    }

    static func references(in content: String) -> [Reference] {
        let text = content as NSString
        return referenceRegex.matches(in: content, range: NSRange(location: 0, length: text.length)).map { match in
            let name = text.substring(with: match.range(at: 2))
                .replacingOccurrences(of: #"\\([\\\[\]])"#, with: "$1", options: .regularExpression)
            return Reference(range: match.range, pathRange: match.range(at: 3),
                             path: text.substring(with: match.range(at: 3)), name: name, isImage: match.range(at: 1).length != 0)
        }
    }

    static func importImage(_ encoded: String, named name: String, noteID: String, in root: URL, cipher: NoteCipher? = nil) throws -> NoteAttachment {
        guard encoded.utf8.count <= ((maxImageBytes + 2) / 3) * 4,
              let data = Data(base64Encoded: encoded), data.count <= maxImageBytes,
              let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let suffix = imageExtension(source) else { throw CocoaError(.fileReadCorruptFile) }
        let key = NoteFiles.noteKey(noteID)
        let saved = attachment(named: name.isEmpty ? "Image.\(suffix)" : name, suffix: suffix, isImage: true, key: key)
        let folder = try prepareFolder(in: root, key: key)
        try NoteFiles.installNewFile(cipher?.sealAttachment(data) ?? data, at: folder.appendingPathComponent(saved.filename), privateRecord: true)
        return saved
    }

    static func importFile(_ original: URL, noteID: String, in root: URL, cipher: NoteCipher? = nil) throws -> NoteAttachment {
        let source = original.resolvingSymlinksInPath()
        guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let suffix = CGImageSourceCreateWithURL(source as CFURL, sourceOptions).flatMap(imageExtension)
        let key = NoteFiles.noteKey(noteID)
        let saved = attachment(named: original.lastPathComponent, suffix: suffix ?? source.pathExtension, isImage: suffix != nil, key: key)
        let folder = try prepareFolder(in: root, key: key)
        if let cipher {
            let data = try Data(contentsOf: source, options: .mappedIfSafe)
            try NoteFiles.installNewFile(cipher.sealAttachment(data), at: folder.appendingPathComponent(saved.filename), privateRecord: true)
            return saved
        }
        let stage = folder.appendingPathComponent(".inkflit-attachment-\(UUID())")
        defer { try? files.removeItem(at: stage) }
        try files.copyItem(at: source, to: stage)
        try files.moveItem(at: stage, to: folder.appendingPathComponent(saved.filename))
        return saved
    }

    private static func splitPath(_ path: String) throws -> (String, String) {
        let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard components.count == 2,
              components[0].range(of: #"\A[A-Za-z0-9_-]+\z"#, options: .regularExpression) != nil else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let (key, filename) = (components[0], components[1])
        let parts = filename.split(separator: ".", omittingEmptySubsequences: false)
        guard let stem = parts.first, let id = UUID(uuidString: String(stem)),
              stem == id.uuidString.lowercased(), parts.count <= 2,
              parts.count == 1 || validExtension(String(parts[1])) else { throw CocoaError(.fileReadInvalidFileName) }
        return (key, filename)
    }

    static func file(_ path: String, in root: URL) throws -> URL {
        let (key, filename) = try splitPath(path)
        if try NoteFiles.directoryExists(NoteFiles.attachmentsURL(root)) {
            let folder = NoteFiles.attachmentFolder(root, key: key)
            if let url = try existingFile(filename, in: folder) { return url }
        }
        // Raw Markdown references may have been copied into another note or an older backup.
        for folder in try NoteFiles.archivedAttachmentFolders(root, key: key) {
            if let url = try existingFile(filename, in: folder) { return url }
        }
        throw CocoaError(.fileReadNoSuchFile)
    }

    private static func existingFile(_ filename: String, in folder: URL) throws -> URL? {
        guard try NoteFiles.directoryExists(folder) else { return nil }
        let url = folder.appendingPathComponent(filename)
        do {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw CocoaError(.fileReadInvalidFileName)
            }
            return url
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    static func recoveryFile(_ path: String, from archive: URL, in root: URL) throws -> URL {
        let (owner, filename) = try splitPath(path)
        let parent = archive.deletingLastPathComponent()
        if parent.lastPathComponent == owner,
           parent.deletingLastPathComponent().path == root.appendingPathComponent("trash").path,
           let archived = try existingFile(filename, in: NoteFiles.archivedAttachmentFolder(archive)) {
            return archived
        }
        return try file(path, in: root)
    }

    static func restore(_ content: String, from archive: URL, noteID: String, in root: URL, protectedOwner: String? = nil) throws -> String {
        let matches = references(in: content)
        let sourceParent = archive.deletingLastPathComponent()
        let inTrash = sourceParent.deletingLastPathComponent().path == root.appendingPathComponent("trash").path
        let archived = NoteFiles.archivedAttachmentFolder(archive)
        let hasArchive = try inTrash && NoteFiles.directoryExists(archived)
        guard hasArchive || !matches.isEmpty else { return content }
        let key = NoteFiles.noteKey(noteID)
        let base = try prepareBase(in: root)
        let stage = base.appendingPathComponent(".inkflit-restore-\(UUID())")
        defer { try? files.removeItem(at: stage) }
        if hasArchive { try files.copyItem(at: archived, to: stage) }
        else { try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
        var restored: [String: String] = [:]
        let result = NSMutableString(string: content)
        for match in matches.reversed() {
            let range = match.pathRange, path = match.path
            // A pasted link to another note retains the protection of its owner.
            if let protectedOwner, !path.hasPrefix(protectedOwner + "/") { continue }
            if let previous = restored[path] {
                result.replaceCharacters(in: range, with: previous)
                continue
            }
            let (owner, filename) = try splitPath(path)
            let copied = hasArchive && owner == sourceParent.lastPathComponent
                ? try existingFile(filename, in: archived) : nil
            var restoredFilename = filename
            if copied == nil {
                let source: URL
                do { source = try file(path, in: root) }
                catch let error as CocoaError where error.code == .fileReadNoSuchFile { continue }
                if try existingFile(filename, in: stage) != nil {
                    restoredFilename = attachment(named: "", suffix: source.pathExtension, isImage: false, key: key).filename
                }
                try files.copyItem(at: source, to: stage.appendingPathComponent(restoredFilename))
            }
            let replacement = key + "/" + restoredFilename
            restored[path] = replacement
            result.replaceCharacters(in: range, with: replacement)
        }
        if hasArchive || !restored.isEmpty {
            try files.moveItem(at: stage, to: NoteFiles.attachmentFolder(root, key: key))
        }
        return result as String
    }

    static func isEncrypted(_ url: URL) throws -> Bool {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try file.read(upToCount: NoteCipher.attachmentHeader.count) == NoteCipher.attachmentHeader
    }

    static func preview(_ url: URL, maxPixels: Int = 8192, decrypted: Data? = nil) -> NSImage? {
        guard let source = decrypted.map({ CGImageSourceCreateWithData($0 as CFData, sourceOptions) }) ?? CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
              let image = thumbnail(source, maxPixels: maxPixels) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }

    static func hoverThumbnail(_ url: URL, decrypted: Data? = nil) -> String? {
        guard let source = decrypted.map({ CGImageSourceCreateWithData($0 as CFData, sourceOptions) }) ?? CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
              let image = thumbnail(source, maxPixels: 480) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data.base64EncodedString()
    }

    private static func prepareBase(in root: URL) throws -> URL {
        let folder = NoteFiles.attachmentsURL(root)
        if try !NoteFiles.directoryExists(folder) {
            try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        return folder
    }

    private static func prepareFolder(in root: URL, key: String) throws -> URL {
        guard !key.isEmpty else { throw CocoaError(.fileReadInvalidFileName) }
        _ = try prepareBase(in: root)
        let folder = NoteFiles.attachmentFolder(root, key: key)
        if try !NoteFiles.directoryExists(folder) {
            try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        return folder
    }

    private static func validExtension(_ value: String) -> Bool {
        value.range(of: #"\A[a-z0-9]{1,16}\z"#, options: .regularExpression) != nil
    }

    private static func attachment(named name: String, suffix: String, isImage: Bool, key: String) -> NoteAttachment {
        let id = UUID().uuidString.lowercased()
        let suffix = suffix.lowercased()
        return NoteAttachment(filename: validExtension(suffix) ? "\(id).\(suffix)" : id, key: key, name: name, isImage: isImage)
    }

    private static func imageExtension(_ source: CGImageSource) -> String? {
        guard let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String), type.conforms(to: .image),
              let suffix = type.preferredFilenameExtension,
              thumbnail(source, maxPixels: 64) != nil else { return nil }
        return suffix
    }

    private static func thumbnail(_ source: CGImageSource, maxPixels: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }
}

final class ImagePreviewCanvas: NSView {
    private let image: NSImage
    private(set) var zoom: CGFloat = 1
    private var pan = NSPoint.zero
    private var dragLocation: NSPoint?

    init(image: NSImage, name: String) {
        self.image = image
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(name)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var imageRect: NSRect {
        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height) * zoom
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        return NSRect(x: bounds.midX - size.width / 2 + pan.x, y: bounds.midY - size.height / 2 + pan.y,
                      width: size.width, height: size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    func zoomBy(_ factor: CGFloat, at anchor: NSPoint? = nil) {
        let old = zoom
        zoom = min(8, max(0.25, zoom * factor))
        let anchor = anchor ?? NSPoint(x: bounds.midX, y: bounds.midY)
        let ratio = zoom / old
        moveImage(dx: (pan.x + bounds.midX - anchor.x) * (ratio - 1),
                  dy: (pan.y + bounds.midY - anchor.y) * (ratio - 1))
    }

    func zoomToFit() {
        zoom = 1
        pan = .zero
        needsDisplay = true
    }

    private func moveImage(dx: CGFloat, dy: CGFloat) {
        let rect = imageRect
        let maxX = max(0, (rect.width - bounds.width) / 2), maxY = max(0, (rect.height - bounds.height) / 2)
        pan = NSPoint(x: min(maxX, max(-maxX, pan.x + dx)), y: min(maxY, max(-maxY, pan.y + dy)))
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        dragLocation = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let previous = dragLocation {
            moveImage(dx: point.x - previous.x, dy: point.y - previous.y)
        }
        dragLocation = point
    }

    override func mouseUp(with event: NSEvent) { dragLocation = nil }

    override func magnify(with event: NSEvent) {
        zoomBy(max(0.01, 1 + event.magnification), at: convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            zoomBy(exp(event.scrollingDeltaY * 0.02), at: convert(event.locationInWindow, from: nil))
        } else {
            moveImage(dx: event.scrollingDeltaX, dy: -event.scrollingDeltaY)
        }
    }
}

final class ImagePreviewPanel: NSPanel {
    var didDismiss: (() -> Void)?
    override var canBecomeKey: Bool { true }
    let canvas: ImagePreviewCanvas

    init(image: NSImage, name: String, screen: NSScreen) {
        canvas = ImagePreviewCanvas(image: image, name: name)
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        title = name
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        appearance = NSAppearance(named: .darkAqua)
        let backdrop = NSVisualEffectView()
        backdrop.blendingMode = .behindWindow
        backdrop.material = .hudWindow
        backdrop.state = .active
        backdrop.alphaValue = 0.78

        let fit = NSButton(title: L("attachment.fit"), target: self, action: #selector(fitImage))
        fit.bezelStyle = .rounded
        fit.contentTintColor = .white
        let controls = NSStackView(views: [
            previewButton("minus", label: "attachment.zoomOut", action: #selector(zoomOut)),
            fit,
            previewButton("plus", label: "attachment.zoomIn", action: #selector(zoomIn)),
            previewButton("xmark", label: "attachment.close", action: #selector(dismiss))
        ])
        controls.spacing = 4
        controls.translatesAutoresizingMaskIntoConstraints = false
        let toolbar = NSBox()
        toolbar.boxType = .custom
        toolbar.cornerRadius = 12
        toolbar.borderWidth = 1
        toolbar.borderColor = NSColor(white: 0.29, alpha: 1)
        toolbar.fillColor = NSColor(white: 0.12, alpha: 1)
        toolbar.contentViewMargins = .zero
        let toolbarContent = NSView()
        toolbar.contentView = toolbarContent
        toolbarContent.addSubview(controls)
        let container = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        for view in [backdrop, canvas, toolbar] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
        contentView = container
        let visible = screen.visibleFrame
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: container.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: visible.minX - screen.frame.minX + 24),
            canvas.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: visible.maxX - screen.frame.maxX - 24),
            canvas.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 12),
            canvas.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: screen.frame.minY - visible.minY - 24),
            toolbar.topAnchor.constraint(equalTo: container.topAnchor, constant: screen.frame.maxY - visible.maxY + 12),
            toolbar.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
            controls.leadingAnchor.constraint(equalTo: toolbarContent.leadingAnchor, constant: 6),
            controls.trailingAnchor.constraint(equalTo: toolbarContent.trailingAnchor, constant: -6),
            controls.topAnchor.constraint(equalTo: toolbarContent.topAnchor, constant: 4),
            controls.bottomAnchor.constraint(equalTo: toolbarContent.bottomAnchor, constant: -4)
        ])
        container.layoutSubtreeIfNeeded()
    }

    private func previewButton(_ symbol: String, label: String, action: Selector) -> NSButton {
        let title = L(label)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
        let button = NSButton(image: image ?? NSImage(), target: self, action: action)
        button.bezelStyle = .rounded
        button.contentTintColor = .white
        button.toolTip = title
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
        return button
    }

    @objc private func fitImage() { canvas.zoomToFit() }
    @objc private func zoomIn() { canvas.zoomBy(1.25) }
    @objc private func zoomOut() { canvas.zoomBy(0.8) }

    override func cancelOperation(_ sender: Any?) { dismiss() }
    override func performClose(_ sender: Any?) { dismiss() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { dismiss() }
        else if !handleZoomKey(event) { super.keyDown(with: event) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        (event.modifierFlags.contains(.command) && handleZoomKey(event)) || super.performKeyEquivalent(with: event)
    }

    private func handleZoomKey(_ event: NSEvent) -> Bool {
        switch event.charactersIgnoringModifiers {
        case "+", "=": zoomIn()
        case "-": zoomOut()
        case "0": fitImage()
        default: return false
        }
        return true
    }

    @objc func dismiss() {
        orderOut(nil)
        didDismiss?()
    }
}
