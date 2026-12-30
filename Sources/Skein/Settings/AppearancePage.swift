import AppKit
import SwiftUI

struct AppearancePage: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Picker("Window", selection: $settings.appearance) {
                    Text("Like the Mac").tag(AppSettings.Appearance.system)
                    Text("Light").tag(AppSettings.Appearance.light)
                    Text("Dark").tag(AppSettings.Appearance.dark)
                }
                ThemePicker(title: "Light theme", standard: .light, name: $settings.lightTheme)
                ThemePicker(title: "Dark theme", standard: .dark, name: $settings.darkTheme)
                LabeledContent("Opacity") {
                    HStack(spacing: 10) {
                        Slider(value: opacity, in: range) { Text("Opacity") }.labelsHidden().frame(width: 140)
                        Text("\(settings.opacity)%")
                            .monospacedDigit().foregroundStyle(.primary).frame(width: 40, alignment: .trailing)
                    }
                }
            }
            Section("Text") {
                Picker("Font", selection: $settings.fontFamily) {
                    Text("JetBrains Mono").tag(String?.none)
                    Divider()
                    ForEach(families, id: \.self) { Text($0).tag(Optional($0)) }
                }
                LabeledContent("Size") {
                    HStack(spacing: 6) {
                        Text("\(settings.fontSize) points").monospacedDigit().foregroundStyle(.primary)
                        Stepper("Size", value: $settings.fontSize, in: AppSettings.fontSizes).labelsHidden()
                    }
                }
                LabeledContent("Line height") {
                    HStack(spacing: 6) {
                        Text("\(settings.lineHeight)%").monospacedDigit().foregroundStyle(.primary)
                        Stepper("Line height", value: $settings.lineHeight, in: AppSettings.lineHeights, step: 10)
                            .labelsHidden()
                    }
                }
            }
            Section("Cursor") {
                Picker("Shape", selection: $settings.cursorShape) {
                    Text("Bar").tag(AppSettings.CursorShape.bar)
                    Text("Block").tag(AppSettings.CursorShape.block)
                    Text("Underline").tag(AppSettings.CursorShape.underline)
                }
                Toggle("Blinks", isOn: $settings.cursorBlinks)
            }
        }
        .formStyle(.grouped)
    }

    private var range: ClosedRange<Double> {
        Double(AppSettings.opacities.lowerBound) ... Double(AppSettings.opacities.upperBound)
    }

    /// In steps of five percent, without the marks that a slider draws for steps.
    private var opacity: Binding<Double> {
        Binding(
            get: { Double(settings.opacity) }, set: { settings.opacity = Int(($0 / 5).rounded()) * 5 }
        )
    }

    /// The fonts of this Mac whose characters all have the same width. A chosen one that is gone stays in the list.
    private var families: [String] {
        var found = Self.installed
        if let family = settings.fontFamily, !found.contains(family) { found.append(family) }
        return found
    }

    private static let installed: [String] = {
        let names = NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? []
        let families = Set(names.compactMap { NSFont(name: $0, size: 13)?.familyName })
        return families.filter { !$0.hasPrefix(".") && $0 != "JetBrains Mono" }.sorted()
    }()
}
