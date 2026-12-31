import SwiftUI
import UnboundCore
import UnboundRendering

struct ReadingAppearance: View {
    let reader: ReaderWindow
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if let reading = reader.display.reading {
            VStack(alignment: .leading, spacing: 16) {
                if reading.mode == .reader {
                    typeControls(reading.style)
                } else {
                    Text("Original pages").font(.headline)
                    Toggle("Dim bright pages", isOn: reader.dimming)
                        .accessibilityIdentifier("original.dim")
                    Text("Dimming changes the display only. The PDF keeps its original colors.")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
            .frame(width: 336)
        }
    }

    @ViewBuilder private func typeControls(_ style: ReaderStyle) -> some View {
        HStack {
            Text("Reading appearance").font(.headline)
            Spacer()
            Button("Reset") { reader.apply(ReaderStyle()) }
                .controlSize(.small)
                .disabled(style == ReaderStyle())
                .accessibilityIdentifier("type.reset")
                .help("Restore the default typography and follow the app appearance")
        }
        HStack {
            Text("Typeface")
            Spacer()
            Picker("Typeface", selection: binding(\.face, fallback: style)) {
                Text("Serif").tag(ReaderStyle.Face.serif)
                Text("Sans Serif").tag(ReaderStyle.Face.sans)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityIdentifier("type.face")
        }
        HStack(spacing: 12) {
            Button {
                reader.resizeText(by: -1)
            } label: {
                Label("Smaller text", systemImage: "textformat.size.smaller")
            }
            .disabled(style.pointSize <= 13)
            .accessibilityIdentifier("type.smaller")
            .help("Smaller text (⌘−)")
            Text("\(style.pointSize) pt")
                .font(.body.monospacedDigit())
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Text size")
                .accessibilityValue("\(style.pointSize) points")
                .accessibilityIdentifier("type.size")
            Button {
                reader.resizeText(by: 1)
            } label: {
                Label("Larger text", systemImage: "textformat.size.larger")
            }
            .disabled(style.pointSize >= 38)
            .accessibilityIdentifier("type.larger")
            .help("Larger text (⌘+)")
        }
        .controlSize(.large)
        .labelStyle(.iconOnly)
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                Text("Line width")
                Slider(
                    value: Binding(
                        get: { Double(style.measure) },
                        set: {
                            binding(\.measure, fallback: style).wrappedValue = 10 * Int(($0 / 10).rounded())
                        }
                    ), in: 380...920
                ) { Text("Line width") }
                .labelsHidden()
                .accessibilityValue("\(style.measure) points")
                .accessibilityIdentifier("type.width")
            }
            GridRow {
                Text("Line spacing")
                Slider(
                    value: Binding(
                        get: { style.lineHeight },
                        set: {
                            binding(\.lineHeight, fallback: style).wrappedValue = ($0 * 20).rounded() / 20
                        }
                    ), in: 1.15...2
                ) {
                    Text("Line spacing")
                }
                .labelsHidden()
                .accessibilityValue(Text(style.lineHeight, format: .percent))
                .accessibilityIdentifier("type.spacing")
            }
        }
        Divider()
        HStack(alignment: .top, spacing: 8) {
            ForEach(ReaderStyle.Palette.allCases, id: \.self) { palette in
                swatch(palette, style: style)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reader palette")
        Text("App follows the appearance in Settings.")
            .font(.callout)
            .accessibilityIdentifier("palette.explanation")
    }

    private func binding<Value>(_ property: WritableKeyPath<ReaderStyle, Value>, fallback: ReaderStyle)
        -> Binding<Value>
    {
        Binding(
            get: { (reader.display.reading?.style ?? fallback)[keyPath: property] },
            set: { change in
                guard var current = reader.display.reading?.style else { return }
                current[keyPath: property] = change
                reader.apply(current)
            })
    }

    private func swatch(_ palette: ReaderStyle.Palette, style: ReaderStyle) -> some View {
        let colors = palette.colors(
            system: scheme == .light ? .light : .dark, increasedContrast: contrast == .increased)
        let selected = palette == style.palette
        let paper = RoundedRectangle(cornerRadius: 9)
        return Button {
            binding(\.palette, fallback: style).wrappedValue = palette
        } label: {
            VStack(spacing: 7) {
                Text(verbatim: "Aa")
                    .font(.system(size: 20, design: style.face == .serif ? .serif : .default))
                    .foregroundStyle(Color(nsColor: NSColor(readerRGB: colors.ink)))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color(nsColor: NSColor(readerRGB: colors.canvas)), in: paper)
                    .overlay(paper.strokeBorder(.primary.opacity(contrast == .increased ? 0.7 : 0.34)))
                    .overlay {
                        if selected {
                            paper.strokeBorder(.tint, lineWidth: 2.5).padding(-3)
                        }
                    }
                Text(palette.title)
                    .font(.caption.weight(selected ? .bold : .regular))
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(palette == .automatic ? Text("Follow app appearance") : Text(palette.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("palette.\(palette.rawValue)")
    }
}

extension ReaderStyle.Palette {
    fileprivate var title: LocalizedStringKey {
        switch self {
        case .automatic: "App"
        case .light: "Light"
        case .paper: "Paper"
        case .sepia: "Sepia"
        case .dark: "Dark"
        }
    }
}

extension ReaderWindow {
    fileprivate func apply(_ style: ReaderStyle) {
        do { try setStyle(style) } catch { failedToRender() }
    }

    fileprivate func resizeText(by amount: Int) {
        guard var style = display.reading?.style, display.reading?.mode == .reader else { return }
        style.pointSize = min(38, max(13, style.pointSize + amount))
        apply(style)
    }

    fileprivate var dimming: Binding<Bool> {
        Binding(
            get: { self.dimOriginal },
            set: { value in
                do { try self.setDimming(value) } catch { self.failedToRender() }
            })
    }
}

extension FocusedValues {
    @Entry var appearanceSheet: Binding<Bool>?
}

struct ReadingAppearanceCommands: Commands {
    @FocusedValue(\.appearanceSheet) private var appearanceSheet
    @FocusedValue(ReaderWindow.self) private var reader

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            let reading = reader?.display.reading
            let size = reading?.mode == .reader ? reading?.style.pointSize : nil
            Divider()
            Button("Reading Appearance…") {
                reader?.finder.dismiss()
                appearanceSheet?.wrappedValue = true
            }
            .disabled(reading == nil || appearanceSheet == nil || reader?.pages.isPresented == true)
            if reading?.mode == .original {
                Button("Zoom In") { reader?.zoom.perform(.zoomIn) }
                    .keyboardShortcut("=")
                    .disabled(reader?.zoom.canPerform(.zoomIn) != true)
                Button("Zoom Out") { reader?.zoom.perform(.zoomOut) }
                    .keyboardShortcut("-")
                    .disabled(reader?.zoom.canPerform(.zoomOut) != true)
                Button("Actual Size") { reader?.zoom.perform(.actualSize) }
                    .keyboardShortcut("0")
                    .disabled(reader?.zoom.canPerform(.actualSize) != true)
                Button("Zoom to Fit") { reader?.zoom.perform(.fit) }
                    .keyboardShortcut("9")
                    .disabled(reader?.zoom.canPerform(.fit) != true)
            } else {
                Button("Larger Text") { reader?.resizeText(by: 1) }
                    .keyboardShortcut("=")
                    .disabled((size ?? 38) >= 38)
                Button("Smaller Text") { reader?.resizeText(by: -1) }
                    .keyboardShortcut("-")
                    .disabled((size ?? 13) <= 13)
                Button("Default Text Size") {
                    if let size { reader?.resizeText(by: ReaderStyle().pointSize - size) }
                }
                .keyboardShortcut("0")
                .disabled(size == nil || size == ReaderStyle().pointSize)
            }
            Toggle("Dim Original Pages", isOn: reader?.dimming ?? .constant(false))
                .disabled(reading?.mode != .original)
        }
    }
}
