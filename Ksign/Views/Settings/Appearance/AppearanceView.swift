//
//  AppearanceView.swift
//  Feather
//
//  Created by samara on 7.05.2025.
//
//  xSign: giao diện theo mẫu Zsign (xem trước, màu chủ đạo 3 chế độ, sáng/tối, biểu tượng).
//

import SwiftUI
import NimbleViews

struct AppearanceView: View {
    @AppStorage("Feather.userInterfaceStyle") private var _userIntefacerStyle: Int = UIUserInterfaceStyle.unspecified.rawValue
    @StateObject private var _accent = AccentColorManager.shared
    
    @State private var _mode: Int = AccentColorManager.shared.mode.rawValue
    @State private var _preset: Int = AccentColorManager.shared.presetIndex
    @State private var _customColor: Color = Color(xsignHex: AccentColorManager.shared.customHex)
    
    @State private var _icon: XSignIconChoice = .current
    @State private var _iconError: String?
    
    private var _accentColor: Color { _accent.currentAccentColor }
    
    var body: some View {
        NBList(.localized("Giao diện")) {
            _preview()
            _languageSection()
            _accentSection()
            _styleSection()
            _iconSection()
        }
        .onAppear { _icon = .current }
        .alert(
            Text("Không đổi được biểu tượng"),
            isPresented: Binding(get: { _iconError != nil }, set: { if !$0 { _iconError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: _iconError ?? "")
        }
        .onChange(of: _userIntefacerStyle) { value in
            if let style = UIUserInterfaceStyle(rawValue: value) {
                UIApplication.topViewController()?.view.window?.overrideUserInterfaceStyle = style
            }
        }
    }
}

// MARK: - Sections
extension AppearanceView {
    @ViewBuilder
    private func _preview() -> some View {
        Section {
            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    Image(_icon.light.previewName)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: Bundle.main.name).font(.headline)
                        Text("Xem trước màu chủ đạo")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                Text("Nút mẫu")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Capsule().fill(_accentColor))
            }
            .padding(.vertical, 4)
            .animation(.easeInOut(duration: 0.2), value: _accentColor)
        }
    }
    
    @ViewBuilder
    private func _languageSection() -> some View {
        Section {
            NavigationLink(destination: LanguagePickerView()) {
                HStack(spacing: 12) {
                    Image(systemName: "globe")
                        .font(.title3)
                        .foregroundStyle(_accentColor)
                        .frame(width: 26)
                    Text("Ngôn ngữ")
                    Spacer()
                    Text(verbatim: AppLanguage.current.title)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
    
    @ViewBuilder
    private func _accentSection() -> some View {
        Section {
            Picker("Màu chủ đạo", selection: $_mode) {
                Text("Theo máy").tag(0)
                Text("Chọn sẵn").tag(1)
                Text("Tùy chỉnh").tag(2)
            }
            .pickerStyle(.segmented)
            .onChange(of: _mode) { value in
                _accent.mode = AccentColorManager.Mode(rawValue: value) ?? .device
            }
            
            switch _mode {
            case 1:
                _presetGrid()
            case 2:
                ColorPicker("Chọn màu tùy ý", selection: $_customColor, supportsOpacity: false)
                    .onChange(of: _customColor) { value in
                        _accent.customHex = value.hexString
                    }
            default:
                NavigationLink(destination: DeviceColorPickerView()) {
                    HStack(spacing: 12) {
                        Image(systemName: "iphone")
                            .font(.title3)
                            .foregroundStyle(_accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Tự động theo máy")
                            Text(verbatim: DeviceInfo.modelName + (DeviceInfo.selectedColor.map { " · \($0.name)" } ?? ""))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            if DeviceInfo.selectedColor == nil {
                                Text("Chạm để chọn màu máy")
                                    .font(.footnote)
                                    .foregroundStyle(_accentColor)
                            }
                        }
                        Spacer()
                        Circle().fill(_accentColor).frame(width: 24, height: 24)
                    }
                }
            }
        } header: {
            Text("Màu chủ đạo")
        } footer: {
            Text("Áp cho nút, tab, điểm nhấn trong toàn app.")
        }
    }
    
    @ViewBuilder
    private func _presetGrid() -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 5)
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(AccentColorManager.presets.indices, id: \.self) { index in
                let color = Color(xsignHex: AccentColorManager.presets[index].hex)
                Button {
                    _preset = index
                    _accent.presetIndex = index
                } label: {
                    ZStack {
                        Circle().fill(color).frame(width: 38, height: 38)
                        if _preset == index {
                            Circle().strokeBorder(Color.primary, lineWidth: 2).frame(width: 46, height: 46)
                            Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(.white)
                        }
                    }
                    .frame(width: 48, height: 48)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AccentColorManager.presets[index].name)
            }
        }
        .padding(.vertical, 6)
    }
    
    @ViewBuilder
    private func _styleSection() -> some View {
        Section {
            Picker("Sáng & Tối", selection: $_userIntefacerStyle) {
                Text("Hệ thống").tag(UIUserInterfaceStyle.unspecified.rawValue)
                Text("Sáng").tag(UIUserInterfaceStyle.light.rawValue)
                Text("Tối").tag(UIUserInterfaceStyle.dark.rawValue)
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Sáng & Tối")
        }
    }
    
    /// xSign v2.7.0: chọn riêng biểu tượng sáng và biểu tượng tối
    @ViewBuilder
    private func _iconSection() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("Icon sáng").font(.subheadline.weight(.semibold))
                HStack(alignment: .top, spacing: 0) {
                    ForEach(XSignLightIcon.allCases) { icon in
                        _iconButton(
                            title: Text(verbatim: icon.title),
                            preview: icon.previewName,
                            isSelected: _icon.light == icon,
                            isDark: false
                        ) {
                            _setIcon(XSignIconChoice(light: icon, dark: _icon.dark))
                        }
                    }
                }
                
                Divider()
                
                Text("Icon tối").font(.subheadline.weight(.semibold))
                HStack(alignment: .top, spacing: 0) {
                    ForEach(XSignDarkIcon.allCases) { icon in
                        _iconButton(
                            title: icon == .off ? Text("Không") : Text(verbatim: icon.title),
                            preview: icon.previewName,
                            isSelected: _icon.dark == icon,
                            isDark: true
                        ) {
                            _setIcon(XSignIconChoice(light: _icon.light, dark: icon))
                        }
                    }
                }
            }
            .padding(.vertical, 6)
            .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
        } header: {
            Text("Biểu tượng ứng dụng")
        }
    }
    
    /// `preview` = nil là ô "Không"
    private func _iconButton(
        title: Text,
        preview: String?,
        isSelected: Bool,
        isDark: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Group {
                    if let preview {
                        Image(preview)
                            .resizable()
                            .scaledToFit()
                    } else {
                        ZStack {
                            Color(UIColor.tertiarySystemFill)
                            Image(systemName: "nosign")
                                .font(.system(size: 22))
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    if isDark && preview != nil {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.xsignDarkIconBorder, lineWidth: 3)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(_accentColor, lineWidth: 2)
                        .frame(width: 60, height: 60)
                        .opacity(isSelected ? 1 : 0)
                )
                .overlay(alignment: .bottomTrailing) {
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 18))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Color.white, _accentColor)
                            .offset(x: 5, y: 5)
                    }
                }
                .frame(width: 60, height: 60)
                title
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(isSelected ? _accentColor : Color.primary)
            }
            .frame(maxWidth: .infinity)
        }
        // bắt buộc: nhiều nút trên cùng một hàng List
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
    
    private func _setIcon(_ choice: XSignIconChoice) {
        guard choice != _icon, UIApplication.shared.supportsAlternateIcons else { return }
        
        UIApplication.shared.setAlternateIconName(choice.alternateName) { error in
            DispatchQueue.main.async {
                if let error {
                    _iconError = error.localizedDescription
                } else {
                    _icon = choice
                }
            }
        }
    }
}

// MARK: - Biểu tượng ứng dụng
/// Mỗi cặp sáng/tối là một bộ `.appiconset` đóng sẵn: `XIcon_<sáng>_<tối>`.
/// Riêng Finder + xSign v1 là bộ mặc định `AppIcon`.
enum XSignLightIcon: String, CaseIterable, Identifiable {
    case finder, xcode, v1, v2, v3
    
    var id: String { rawValue }
    var previewName: String { "IconPreview_\(rawValue)" }
    var title: String {
        switch self {
        case .finder: return "Finder"
        case .xcode: return "xCode"
        case .v1: return "xSign v1"
        case .v2: return "xSign v2"
        case .v3: return "xSign v3"
        }
    }
}

enum XSignDarkIcon: String, CaseIterable, Identifiable {
    case off = "none", v1, v2, v3
    
    var id: String { rawValue }
    var previewName: String? { self == .off ? nil : "IconPreview_\(rawValue)" }
    var title: String { self == .off ? "" : "xSign \(rawValue)" }
}

struct XSignIconChoice: Equatable {
    var light: XSignLightIcon
    var dark: XSignDarkIcon
    
    static let standard = XSignIconChoice(light: .finder, dark: .v1)
    
    var alternateName: String? {
        self == .standard ? nil : "XIcon_\(light.rawValue)_\(dark.rawValue)"
    }
    
    static var current: XSignIconChoice {
        let parts = (UIApplication.shared.alternateIconName ?? "").split(separator: "_").map(String.init)
        guard
            parts.count == 3, parts[0] == "XIcon",
            let light = XSignLightIcon(rawValue: parts[1]),
            let dark = XSignDarkIcon(rawValue: parts[2])
        else { return .standard }
        return XSignIconChoice(light: light, dark: dark)
    }
}

extension Color {
    /// Viền nhận biết biểu tượng tối
    static let xsignDarkIconBorder = Color(UIColor { t in
        t.userInterfaceStyle == .dark
        ? UIColor(white: 0.38, alpha: 1)
        : UIColor(white: 0.10, alpha: 1)
    })
}

// MARK: - Ngôn ngữ (Tiếng Việt / English)
enum AppLanguage: String, CaseIterable, Identifiable {
    case vi, en
    
    static let key = "xsign.appLanguage"
    var id: String { rawValue }
    var title: String { self == .vi ? "Tiếng Việt" : "English" }
    
    static var current: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .vi
    }
    
    /// Lưu lựa chọn. SwiftUI đổi ngay nhờ .environment(\.locale); phần dùng String.localized đổi sau khi mở lại app.
    static func apply(_ language: AppLanguage) {
        UserDefaults.standard.set(language.rawValue, forKey: key)
        UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages")
    }
    
    /// Gọi lúc mở app: lần đầu mặc định Tiếng Việt
    static func bootstrap() {
        if UserDefaults.standard.string(forKey: key) == nil { apply(.vi) }
    }
}

struct LanguagePickerView: View {
    @AppStorage(AppLanguage.key) private var _language: String = AppLanguage.vi.rawValue
    
    var body: some View {
        List {
            Section {
                ForEach(AppLanguage.allCases) { language in
                    Button {
                        _language = language.rawValue
                        AppLanguage.apply(language)
                    } label: {
                        HStack {
                            Text(verbatim: language.title).foregroundStyle(.primary)
                            Spacer()
                            if _language == language.rawValue {
                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
            } footer: {
                Text("Một số chữ trong app đổi sau khi mở lại app.")
            }
        }
        .navigationTitle(Text("Ngôn ngữ"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
