import SwiftUI

public struct SettingsView: View {
    @Binding var previewOverride: DuoPreviewOverride
    @State private var showPrivacy = false
    @State private var showLicenses = false
    @State private var clearedNotice = false

    let store = AppDataStore.shared

    public init(previewOverride: Binding<DuoPreviewOverride>) {
        self._previewOverride = previewOverride
    }

    public var body: some View {
        Form {
            Section("settings.section.duo") {
                Picker("duo.preview.title", selection: $previewOverride) {
                    Text("duo.preview.auto").tag(DuoPreviewOverride.automatic)
                    Text("duo.preview.tabletop").tag(DuoPreviewOverride.tabletop)
                    Text("duo.preview.book").tag(DuoPreviewOverride.book)
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(CinemaTheme.surfaceBase)

            Section("settings.section.playback") {
                Stepper(
                    value: Binding(
                        get: { store.settings.networkCachingMs },
                        set: { store.settings.networkCachingMs = $0; store.saveNow() }
                    ),
                    in: 300...8000,
                    step: 300
                ) {
                    HStack {
                        Text("settings.cache")
                        Spacer()
                        Text("\(store.settings.networkCachingMs) ms")
                            .foregroundStyle(CinemaTheme.accent)
                            .monospacedDigit()
                    }
                }

                Toggle("settings.hw_decode", isOn: Binding(
                    get: { store.settings.hardwareDecoding },
                    set: { store.settings.hardwareDecoding = $0; store.saveNow() }
                ))

                Toggle("settings.bg_audio", isOn: Binding(
                    get: { store.settings.backgroundAudioEnabled },
                    set: { store.settings.backgroundAudioEnabled = $0; store.saveNow() }
                ))

                Toggle("settings.remember_pos", isOn: Binding(
                    get: { store.settings.rememberPlaybackPosition },
                    set: { store.settings.rememberPlaybackPosition = $0; store.saveNow() }
                ))

                Toggle("settings.auto_sub", isOn: Binding(
                    get: { store.settings.autoLoadMatchingSubtitle },
                    set: { store.settings.autoLoadMatchingSubtitle = $0; store.saveNow() }
                ))

                Toggle("settings.gestures", isOn: Binding(
                    get: { store.settings.gestureSwipeEnabled },
                    set: { store.settings.gestureSwipeEnabled = $0; store.saveNow() }
                ))

                Picker("settings.seek_step", selection: Binding(
                    get: { store.settings.seekStepSeconds },
                    set: { store.settings.seekStepSeconds = $0; store.saveNow() }
                )) {
                    ForEach([5, 10, 15, 30], id: \.self) { sec in
                        Text("\(sec)s").tag(sec)
                    }
                }

                Picker("settings.default_speed", selection: Binding(
                    get: { store.settings.defaultPlaybackRate },
                    set: { store.settings.defaultPlaybackRate = $0; store.saveNow() }
                )) {
                    ForEach([Float(0.75), 1.0, 1.25, 1.5, 2.0], id: \.self) { spd in
                        Text(String(format: "%.2gx", spd)).tag(spd)
                    }
                }
            }
            .listRowBackground(CinemaTheme.surfaceBase)

            Section("settings.section.language") {
                Picker("settings.section.language", selection: Binding(
                    get: { store.settings.preferredLanguage },
                    set: { store.settings.preferredLanguage = $0; store.saveNow() }
                )) {
                    Text("settings.lang.system").tag("system")
                    Text("settings.lang.zh").tag("zh-Hant")
                    Text("settings.lang.en").tag("en")
                }
            }
            .listRowBackground(CinemaTheme.surfaceBase)

            Section("settings.section.data") {
                Button(role: .destructive) {
                    store.clearHistory()
                    clearedNotice = true
                } label: {
                    Text("settings.clear_history")
                }

                Button {
                    LocalLibraryService.shared.clearThumbnailCache()
                    clearedNotice = true
                } label: {
                    Text("settings.clear_thumbs")
                        .foregroundStyle(CinemaTheme.textPrimary)
                }
            }
            .listRowBackground(CinemaTheme.surfaceBase)

            Section("settings.section.privacy") {
                Button("settings.privacy_title") {
                    showPrivacy = true
                }
                .foregroundStyle(CinemaTheme.textPrimary)

                Button("settings.licenses_title") {
                    showLicenses = true
                }
                .foregroundStyle(CinemaTheme.textPrimary)

                HStack {
                    Text("settings.version")
                    Spacer()
                    Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0")
                        .foregroundStyle(CinemaTheme.textSecondary)
                }
            }
            .listRowBackground(CinemaTheme.surfaceBase)
        }
        .scrollContentBackground(.hidden)
        .background(CinemaTheme.stageBlack)
        .navigationTitle("settings.title")
        .sheet(isPresented: $showPrivacy) {
            InfoModalView(titleKey: "settings.privacy_title", bodyKey: "settings.privacy_body")
        }
        .sheet(isPresented: $showLicenses) {
            InfoModalView(titleKey: "settings.licenses_title", bodyKey: "settings.licenses_body")
        }
        .alert("common.done", isPresented: $clearedNotice) {
            Button("common.done", role: .cancel) {}
        }
    }
}

struct InfoModalView: View {
    @Environment(\.dismiss) private var dismiss
    let titleKey: String
    let bodyKey: String

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(LocalizedStringKey(bodyKey))
                    .font(.body)
                    .foregroundStyle(CinemaTheme.textPrimary)
                    .padding(20)
                    .frame(maxWidth: 640, alignment: .leading)
            }
            .background(CinemaTheme.stageBlack)
            .navigationTitle(LocalizedStringKey(titleKey))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("common.close") { dismiss() }
                }
            }
        }
        .sheetBesideHinge(paper: CinemaTheme.stageBlack)
    }
}
