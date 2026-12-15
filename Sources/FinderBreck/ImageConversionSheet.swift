import SwiftUI
import FinderBreckCore

struct ImageConversionRequest: Identifiable { let id = UUID(); let urls: [URL]; let destination: URL }

struct ImageConversionSheet: View {
    let workspace: Workspace
    let request: ImageConversionRequest
    @Environment(\.dismiss) private var dismiss
    @State private var options = ImageConversionOptions(format: .webp, maximumDimension: 0, quality: 0.85)
    @State private var plan: OperationPlan?
    @State private var error: String?

    private static let sizePresets: [(String, Int)] = [
        ("Original", 0),
        ("2400w", 2400),
        ("1600w", 1600),
        ("1200w", 1200),
        ("800w", 800)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Optimize & Convert Images", systemImage: "photo.on.rectangle.angled").font(.title2.bold())
                Spacer()
                Text("\(request.urls.count) \(request.urls.count == 1 ? "image" : "images")").font(.caption).foregroundStyle(.secondary)
            }
            Text("Destination: " + PathFormatter.format(request.destination, as: .tilde))
                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)

            HStack(spacing: 12) {
                Picker("Format", selection: $options.format) {
                    ForEach(ImageOutputFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
            }

            HStack(spacing: 8) {
                Text("Max side:").font(.caption)
                ForEach(Self.sizePresets, id: \.1) { label, value in
                    Button(label) { options.maximumDimension = value }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        .tint(options.maximumDimension == value ? AppTheme.shared.accentColor : .secondary)
                }
                TextField("Custom px", value: $options.maximumDimension, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
            }

            if options.format.supportsQuality {
                HStack {
                    Text("\(options.format.rawValue) quality").font(.caption)
                    Slider(value: $options.quality, in: 0.1...1.0, step: 0.05)
                    Text(options.quality, format: .percent.precision(.fractionLength(0)))
                        .font(.caption.monospacedDigit())
                        .frame(width: 40, alignment: .trailing)
                }
            }

            Text("Creates new files without overwriting existing names. EXIF/GPS metadata is stripped for clean web delivery. Resizing never upscales and preserves aspect ratio.")
                .font(.caption).foregroundStyle(.secondary)

            if let plan {
                List(Array(plan.operations.enumerated()), id: \.offset) { _, operation in
                    HStack {
                        Text(operation.source?.lastPathComponent ?? "")
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        Text(operation.destination.lastPathComponent).foregroundStyle(.tint)
                    }.font(.caption)
                }.frame(height: 170)
            } else if error == nil {
                ProgressView("Checking images…").frame(maxWidth: .infinity, minHeight: 170)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Queue Conversion") {
                    if let plan { workspace.run(plan, label: "Convert Images"); dismiss() }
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
            let result = await Task.detached { Result { try ImageConversion.preview(sources: sources, destination: destination, options: captured) } }.value
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let value): plan = value
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }
}
