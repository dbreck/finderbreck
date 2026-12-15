import SwiftUI
import AppKit

struct FileCompareRequest: Identifiable {
    let id = UUID()
    let left: URL
    let right: URL
}

struct FileDiffSheet: View {
    let request: FileCompareRequest
    @Environment(\.dismiss) private var dismiss
    @State private var sliderPosition: CGFloat = 0.5
    @State private var leftImage: NSImage?
    @State private var rightImage: NSImage?
    @State private var diffLines: [(kind: DiffKind, text: String)] = []
    @State private var error: String?
    @State private var loading = true

    enum DiffKind { case same, added, removed, header }

    private var isImagePair: Bool {
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "avif", "heic", "gif", "tiff", "tif", "bmp"]
        return imageExts.contains(request.left.pathExtension.lowercased()) && imageExts.contains(request.right.pathExtension.lowercased())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(isImagePair ? "Visual Image Compare" : "Text File Diff", systemImage: isImagePair ? "slider.horizontal.below.rectangle" : "doc.text.magnifyingglass")
                    .font(.title2.bold())
                Spacer()
                Text("\(request.left.lastPathComponent)  ↔  \(request.right.lastPathComponent)")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if loading {
                ProgressView("Comparing files…").frame(maxWidth: .infinity, minHeight: 360)
            } else if let error {
                Text(error).foregroundStyle(.red).frame(maxWidth: .infinity, minHeight: 200)
            } else if isImagePair, let leftImg = leftImage, let rightImg = rightImage {
                VStack(spacing: 10) {
                    GeometryReader { geo in
                        ZStack {
                            Image(nsImage: rightImg)
                                .resizable().scaledToFit()
                                .frame(width: geo.size.width, height: geo.size.height)
                            Image(nsImage: leftImg)
                                .resizable().scaledToFit()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .mask(alignment: .leading) {
                                    Rectangle().frame(width: geo.size.width * sliderPosition)
                                }
                            Rectangle()
                                .fill(AppTheme.shared.accentColor)
                                .frame(width: 2, height: geo.size.height)
                                .position(x: geo.size.width * sliderPosition, y: geo.size.height / 2)
                        }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { val in
                            sliderPosition = min(1, max(0, val.location.x / max(1, geo.size.width)))
                        })
                    }
                    .frame(height: 400)
                    .background(Color.black.opacity(0.25), in: .rect(cornerRadius: 8))

                    HStack {
                        Text("Left: \(request.left.lastPathComponent) (\(Int(leftImg.size.width))×\(Int(leftImg.size.height)))").font(.caption)
                        Slider(value: $sliderPosition, in: 0...1)
                        Text("Right: \(request.right.lastPathComponent) (\(Int(rightImg.size.width))×\(Int(rightImg.size.height)))").font(.caption)
                    }
                }
            } else {
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(diffLines.enumerated()), id: \.offset) { _, line in
                            Text(line.text)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(color(for: line.kind))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 1.5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(background(for: line.kind))
                        }
                    }
                }
                .frame(minHeight: 400)
                .background(Color.black.opacity(0.22), in: .rect(cornerRadius: 8))
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 860, height: 560)
        .task {
            let left = request.left, right = request.right, imgMode = isImagePair
            if imgMode {
                leftImage = NSImage(contentsOf: left)
                rightImage = NSImage(contentsOf: right)
                if leftImage == nil || rightImage == nil { error = "Unable to load one or both images." }
                loading = false
            } else {
                let result = await Task.detached { () -> Result<[(DiffKind, String)], Error> in
                    let p = Process(), pipe = Pipe()
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/diff")
                    p.arguments = ["-u", left.path, right.path]
                    p.standardOutput = pipe; p.standardError = pipe
                    do {
                        try p.run()
                        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
                        p.waitUntilExit()
                        let text = String(decoding: data.prefix(512 * 1024), as: UTF8.self)
                        if text.isEmpty { return .success([(.same, "Files are identical.")]) }
                        let parsed: [(DiffKind, String)] = text.components(separatedBy: .newlines).map { line in
                            if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("@@") { return (.header, line) }
                            if line.hasPrefix("+") { return (.added, line) }
                            if line.hasPrefix("-") { return (.removed, line) }
                            return (.same, line)
                        }
                        return .success(parsed)
                    } catch { return .failure(error) }
                }.value
                loading = false
                switch result {
                case .success(let lines): diffLines = lines
                case .failure(let err): error = err.localizedDescription
                }
            }
        }
    }

    private func color(for kind: DiffKind) -> Color {
        switch kind {
        case .added: return .green
        case .removed: return .red
        case .header: return .cyan
        case .same: return .primary
        }
    }

    private func background(for kind: DiffKind) -> Color {
        switch kind {
        case .added: return .green.opacity(0.12)
        case .removed: return .red.opacity(0.12)
        case .header: return .cyan.opacity(0.08)
        case .same: return .clear
        }
    }
}
