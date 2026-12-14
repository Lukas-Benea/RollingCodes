import RollingCodesCore
import SwiftUI

struct IDEAssignmentMenu: View {
    @EnvironmentObject private var service: IDEService
    let assignment: String
    let assign: (String) -> Void
    let add: () -> Void

    var body: some View {
        Menu("Change Assigned IDE") {
            Button("Use Project Type Default") { assign("") }
            Divider()
            ForEach(service.choices) { choice in
                Button { assign(choice.id) } label: {
                    if choice.id == assignment {
                        Label(choice.name, systemImage: "checkmark")
                    } else {
                        Text(choice.name)
                    }
                }
                .disabled(!choice.available)
            }
            Divider()
            Button("Choose Application…", action: add)
        }
    }
}

struct IDESettingsSection: View {
    @EnvironmentObject private var service: IDEService
    @Environment(\.workspacePalette) private var palette
    @Environment(\.locale) private var locale
    @State private var type: IDEProjectType = .java
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Default IDEs").font(.headline).foregroundStyle(palette.text)
                .accessibilityAddTraits(.isHeader)
            Picker("Project Type", selection: $type) {
                ForEach(IDEProjectType.allCases, id: \.self) { kind in
                    Text(LocalizedStringKey(kind.rawValue)).tag(kind)
                }
            }
            Picker("Default IDE", selection: defaultAssignment) {
                Text("Recommended: \(type.recommended.name)").tag("")
                ForEach(service.choices) { choice in
                    if choice.available {
                        Text(choice.name).tag(choice.id)
                    } else {
                        Text("\(choice.name) (unavailable)").tag(choice.id)
                    }
                }
            }
            .accessibilityIdentifier("settings.defaultIDE")

            Button("Choose Application…") {
                Task {
                    do {
                        if let id = try await service.chooseApplication() {
                            try service.setDefault(id, for: type)
                        }
                    } catch { display(error) }
                }
            }
            Button("Refresh Installed IDEs") { Task { await service.refresh() } }
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).strokeBorder(palette.outline).allowsHitTesting(false)
        }
        .task { await service.refresh() }
        .alert("IDE Settings", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private var defaultAssignment: Binding<String> {
        Binding(get: { service.preferences.defaults[type.rawValue] ?? "" }, set: { id in
            do { try service.setDefault(id, for: type) }
            catch { display(error) }
        })
    }

    private func display(_ failure: Error) {
        error = (failure as? ProjectLaunchError)?.message(locale: locale) ?? failure.localizedDescription
    }
}

struct ProjectLaunchSheet: View {
    @EnvironmentObject private var service: IDEService
    @Environment(\.locale) private var locale
    @Environment(\.workspacePalette) private var palette
    let prompt: ProjectLaunchPrompt
    let name: String
    let close: () -> Void
    let useIDE: (String) -> Void
    let chooseApplication: () -> Void
    let locate: () -> Void
    let chooseTarget: (String?) -> Void
    @State private var alternatives = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(name).foregroundStyle(palette.secondary)
            switch prompt.kind {
            case .openWith:
                installedApplications
            case .selectTarget(let targets):
                Text("Several Xcode targets were found. Choose one to open.")
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(targets, id: \.self) { target in
                            Button(target) { chooseTarget(target) }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 170)
                Button("Choose Opening Target…") { chooseTarget(nil) }
            case .failure(let failure):
                Text(failure.message(locale: locale)).fixedSize(horizontal: false, vertical: true)
                if failure == .projectUnavailable {
                    Button("Locate Project…", action: locate)
                } else {
                    if failure == .invalidTarget || failure == .noXcodeTarget {
                        Button("Choose Opening Target…") { chooseTarget(nil) }
                    }
                    if alternatives {
                        installedApplications
                    } else {
                        Button("Open With…") { alternatives = true }
                        Button("Choose Application…", action: chooseApplication)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 460)
        .foregroundStyle(palette.text)
        .background(palette.background)
        .task { await service.refresh() }
    }

    private var title: LocalizedStringKey {
        switch prompt.kind {
        case .openWith: "Open With…"
        case .selectTarget: "Choose Xcode Target"
        case .failure: "Could Not Open Project"
        }
    }

    private var installedApplications: some View {
        VStack(alignment: .leading, spacing: 8) {
            let available = service.choices.filter(\.available)
            if available.isEmpty { Text("No installed IDE was found.") }
            ForEach(available) { application in
                Button(application.name) { useIDE(application.id) }
            }
            Button("Choose Application…", action: chooseApplication)
        }
    }
}
