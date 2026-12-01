import AppKit
import SwiftUI
import WorkLightCore

struct SettingsView: View {
    @State var draft: LampSettings
    @State var hasStoredToken: Bool
    @ObservedObject var updater: GitHubCommitUpdater
    @AppStorage(AppLanguage.defaultsKey) private var appLanguage = AppLanguage.system.rawValue
    @State private var tokenInput: String = ""
    @State private var tokenError: String?

    let save: (LampSettings, String?) -> String?
    let clearToken: () -> Void
    let cancel: () -> Void
    var onLanguageChanged: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                Section(L("General", "Общие")) {
                    LabeledContent(L("Language", "Язык интерфейса")) {
                        Picker(L("Language", "Язык интерфейса"), selection: $appLanguage) {
                            ForEach(AppLanguage.allCases) { lang in
                                Text(lang.title).tag(lang.rawValue)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 160)
                    }
                }

                Section("Home Assistant") {
                    LabeledContent(L("Base URL", "Адрес сервера")) {
                        TextField("http://homeassistant.local:8123", text: $draft.endpoint.baseURLString)
                            .textFieldStyle(.roundedBorder)
                            .monospacedDigit()
                    }
                    LabeledContent(L("Light Entity", "Объект лампы")) {
                        TextField("light.office_lamp", text: $draft.endpoint.entityID)
                            .textFieldStyle(.roundedBorder)
                    }
                    LabeledContent(L("Access Token", "Токен доступа")) {
                        HStack(spacing: 6) {
                            SecureField(
                                hasStoredToken
                                    ? L("Stored in Keychain (leave blank to keep)", "Сохранён в Связке ключей (оставьте пустым)")
                                    : L("Paste Long-Lived Access Token", "Вставьте Long-Lived Access Token"),
                                text: $tokenInput
                            )
                            .textFieldStyle(.roundedBorder)
                            if hasStoredToken {
                                Button(L("Clear", "Очистить")) {
                                    clearToken()
                                    hasStoredToken = false
                                    tokenInput = ""
                                }
                            }
                        }
                    }
                    Toggle(L("Use Yeelight / Xiaomi Miot Color & Day effects", "Эффекты Color и Day для Yeelight / Xiaomi Miot"), isOn: $draft.endpoint.useMiotEffects)
                }

                Section(L("On-Air Signals", "Сигналы статуса")) {
                    slider(L("Busy (Red)", "Занят (красный)"), icon: "minus.circle.fill", tint: .red, value: $draft.busyBrightness, range: 1...100, unit: "%")
                    slider(L("Available", "Свободен"), icon: "checkmark.circle.fill", tint: .green, value: $draft.freeBrightness, range: 1...100, unit: "%")
                }

                Section {
                    Toggle(L("Switch to Busy automatically when microphone is active", "Автоматически включать «Занят» при активном микрофоне"), isOn: $draft.autoBusyOnMicrophone)
                    if draft.autoBusyOnMicrophone {
                        LabeledContent(L("After call ends", "После завершения звонка")) {
                            Picker(L("After call ends", "После завершения звонка"), selection: $draft.callReturnBehavior) {
                                ForEach(CallReturnBehavior.allCases, id: \.self) { behavior in
                                    Text(localizedBehaviorTitle(behavior)).tag(behavior)
                                }
                            }
                            .labelsHidden()
                        }
                    }
                } header: {
                    Text(L("Automatic Call Detection (Local)", "Автоопределение звонков (локально)"))
                } footer: {
                    if draft.autoBusyOnMicrophone {
                        Text(L("Reads CoreAudio hardware active state only — no audio is captured and no microphone permission is required.", "Читает только аппаратный статус CoreAudio — звук не записывается, доступ к микрофону не требуется."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                Section(L("Normal Light", "Обычный свет")) {
                    LabeledContent(L("Mode", "Режим")) {
                        Picker(L("Mode", "Режим"), selection: $draft.normalStyle) {
                            Text(L("White", "Белый")).tag(LampSettings.NormalStyle.white)
                            Text(L("Color", "Цвет")).tag(LampSettings.NormalStyle.color)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .onChange(of: draft.normalStyle) { _, style in
                            if style == .white && draft.normalRGB == 0 { draft.normalRGB = RGB.violet.packed }
                        }
                    }
                    slider(L("Brightness", "Яркость"), icon: "sun.max", value: $draft.normalBrightness, range: 1...100, unit: "%")
                    if draft.normalStyle == .white {
                        slider(L("Color Temp", "Температура"), icon: "thermometer.medium", value: $draft.kelvin, range: 1700...6500, step: 100, unit: " K")
                    } else {
                        ColorPicker(L("Lamp Color", "Цвет лампы"), selection: color, supportsOpacity: false)
                    }
                }

                Section(L("Updates", "Обновления")) {
                    CommitUpdateRowView(updater: updater)
                }
            }
            .formStyle(.grouped)

            HStack {
                if let validationMessage {
                    Text(validationMessage)
                        .foregroundStyle(.red)
                        .font(.callout)
                }
                Spacer()
                Button(L("Cancel", "Отмена"), action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(L("Save", "Сохранить")) {
                    tokenError = save(draft, tokenInput)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .frame(width: 530)
        .frame(minHeight: 650)
        .id(appLanguage)
        .onChange(of: appLanguage) { _, _ in
            onLanguageChanged?()
        }
    }

    private func localizedBehaviorTitle(_ behavior: CallReturnBehavior) -> String {
        switch behavior {
        case .previous: L("Restore previous state", "Вернуть прошлое состояние")
        case .free: L("Switch to Available (Green)", "Переключить на «Свободен» (зелёный)")
        case .normal: L("Switch to Normal Light", "Переключить на обычный свет")
        case .off: L("Turn Off", "Выключить")
        }
    }

    private var canSave: Bool {
        draft.isValid && draft.endpoint.isConfigured
    }

    private var validationMessage: String? {
        if let tokenError { return tokenError }
        if draft.endpoint.normalizedBaseURL == nil {
            return L("Enter a valid http:// or https:// Home Assistant URL.", "Введите корректный URL Home Assistant (http:// или https://).")
        }
        if draft.endpoint.normalizedEntityID == nil {
            return L("Entity ID must look like light.office_lamp.", "ID объекта должен выглядеть как light.office_lamp.")
        }
        if !draft.isValid {
            return L("Choose a color brighter than black.", "Выберите цвет ярче чёрного.")
        }
        return nil
    }

    private func slider(
        _ title: String, icon: String, tint: Color = .secondary, value: Binding<Int>,
        range: ClosedRange<Int>, step: Double = 1, unit: String
    ) -> some View {
        let doubleBinding = Binding<Double>(
            get: { Double(value.wrappedValue) },
            set: { value.wrappedValue = min(max(Int($0.rounded()), range.lowerBound), range.upperBound) }
        )
        return HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(title)
                .frame(width: 112, alignment: .leading)
                .accessibilityHidden(true)
            Slider(value: doubleBinding, in: Double(range.lowerBound)...Double(range.upperBound), step: step) {
                Text(title)
            }
            .labelsHidden()
            .accessibilityValue("\(value.wrappedValue)\(unit)")
            HStack(spacing: 3) {
                NumericField(value: value, range: range, width: range.upperBound > 999 ? 56 : 44, label: title)
                Text(unit.trimmingCharacters(in: .whitespaces))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 14, alignment: .leading)
                    .accessibilityHidden(true)
            }
        }
    }

    private var color: Binding<Color> {
        Binding(
            get: {
                let channels = RGB(packed: draft.normalRGB)?.channels ?? [0, 0, 0]
                return Color(red: Double(channels[0]) / 255, green: Double(channels[1]) / 255, blue: Double(channels[2]) / 255)
            },
            set: { value in
                guard let rgb = NSColor(value).usingColorSpace(.sRGB) else { return }
                let channels = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map {
                    Int((min(max($0, 0), 1) * 255).rounded())
                }
                draft.normalRGB = RGB(channels: channels)?.packed ?? 0
            }
        )
    }
}

/// Commits a typed number on submit or focus loss, so a partially typed value is never clamped
/// mid-entry.
private struct NumericField: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let width: CGFloat
    let label: String
    @State private var text: String
    @FocusState private var focused: Bool

    init(value: Binding<Int>, range: ClosedRange<Int>, width: CGFloat, label: String) {
        _value = value
        self.range = range
        self.width = width
        self.label = label
        _text = State(initialValue: String(value.wrappedValue))
    }

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: width)
            .focused($focused)
            .accessibilityLabel(label)
            .onSubmit(commit)
            .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
            .onChange(of: value) { _, newValue in if !focused { text = String(newValue) } }
    }

    private func commit() {
        let parsed = Int(text.trimmingCharacters(in: .whitespaces)) ?? value
        let clamped = min(max(parsed, range.lowerBound), range.upperBound)
        value = clamped
        text = String(clamped)
    }
}
