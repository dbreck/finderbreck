import SwiftUI
import FinderBreckCore

struct VideoConversionRequest: Identifiable {
    let id = UUID()
    let urls: [URL]
    let destination: URL
}

struct VideoConversionSheet: View {
    let workspace: Workspace
    let request: VideoConversionRequest
    @Environment(\.dismiss) private var dismiss
    @State private var options = VideoConversionOptions(
        format: .mp4,
        resolution: .original,
        codec: .h264,
        stripAudio: false,
        optimizeForWeb: true
    )
    @State private var plan: OperationPlan?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Convert Videos", systemImage: "film").font(.title2.bold())
                Spacer()
                Text("\(request.urls.count) \(request.urls.count == 1 ? "video" : "videos")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("Destination: " + PathFormatter.format(request.destination, as: .tilde))
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            HStack(spacing: 12) {
                Picker("Format", selection: $options.format) {
                    ForEach(VideoOutputFormat.allCases, id: \.self) { format in
                        Text(format.rawValue).tag(format)
                    }
                }
                .pickerStyle(.segmented)
            }

            if options.format.supportsResolution {
                HStack(spacing: 8) {
                    Text("Size:").font(.caption)
                    ForEach(VideoResolution.allCases, id: \.self) { preset in
                        Button(preset.rawValue) { options.resolution = preset }
                            .controlSize(.small)
                            .buttonStyle(.bordered)
                            .tint(options.resolution == preset ? AppTheme.shared.accentColor : .secondary)
                    }
                    if options.format.supportsCodecSelection {
                        Spacer(minLength: 12)
                        Text("Codec:").font(.caption)
                        ForEach(VideoCodec.allCases, id: \.self) { codec in
                            Button(codec.rawValue) { options.codec = codec }
                                .controlSize(.small)
                                .buttonStyle(.bordered)
                                .tint(options.effectiveCodec == codec ? AppTheme.shared.accentColor : .secondary)
                                .disabled(codec == .hevc && !options.supportsHEVC)
                                .help(codec == .hevc && !options.supportsHEVC ? "HEVC is available at Original and 1080p" : "")
                        }
                    }
                }
            }

            if options.format.supportsFastStart || options.format.supportsMute {
                HStack(spacing: 16) {
                    if options.format.supportsFastStart {
                        Toggle("Optimize for web (fast start)", isOn: $options.optimizeForWeb)
                    }
                    if options.format.supportsMute {
                        Toggle("Mute audio", isOn: $options.stripAudio)
                    }
                }
                .font(.caption)
            }

            Text(helperCaption)
                .font(.caption)
                .foregroundStyle(.secondary)

            if let plan {
                List(Array(plan.operations.enumerated()), id: \.offset) { _, operation in
                    HStack {
                        Text(operation.source?.lastPathComponent ?? "")
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        Text(operation.destination.lastPathComponent).foregroundStyle(.tint)
                    }
                    .font(.caption)
                }
                .frame(height: 170)
            } else if error == nil {
                ProgressView("Checking videos…")
                    .frame(maxWidth: .infinity, minHeight: 170)
            }

            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Queue Conversion") {
                    if let plan {
                        workspace.run(plan, label: "Convert Videos")
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(plan == nil || plan?.operations.isEmpty == true)
            }
        }
        .padding(24)
        .frame(width: 760)
        .onChange(of: options) { plan = nil; error = nil }
        .task(id: options) {
            plan = nil; error = nil
            let sources = request.urls, destination = request.destination, captured = options
            let result = await Task.detached {
                Result { try VideoConversion.preview(sources: sources, destination: destination, options: captured) }
            }.value
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let value): plan = value
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }

    private var helperCaption: String {
        if options.format.isAudioOnly {
            return "Creates new M4A audio files without overwriting existing names. Runs in the Transfer Queue so you can keep browsing."
        }
        if options.format.requiresFFmpeg {
            return "Creates new files without overwriting existing names. Uses ffmpeg; resizing never upscales and preserves aspect ratio."
        }
        return "Creates new files without overwriting existing names. Uses native macOS video encoding; resizing never upscales and preserves aspect ratio."
    }
}
