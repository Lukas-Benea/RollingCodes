import RollingCodesCore
import SwiftUI

struct ProjectGitDetails: View {
    let project: LibraryProject
    @State private var git: ProjectGit?

    var body: some View {
        Section("Git") {
            LabeledContent("Git Repository") {
                if let git {
                    Text(repositoryTitle(git.repository))
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            if let git, git.repository == .present {
                LabeledContent("Branch") {
                    if let branch = git.branch { Text(verbatim: branch) }
                    else { Text(git.detached ? "Detached HEAD" : "Unavailable") }
                }
                LabeledContent("Remote") {
                    if let remote = git.remote { Text(verbatim: remote).lineLimit(2).truncationMode(.middle) }
                    else { Text("Unavailable") }
                }
                LabeledContent("Working Tree") { Text(worktreeTitle(git.worktree)) }
            }
        }
        .task(id: project.path) {
            git = nil
            let inspection = Task.detached(priority: .utility) {
                guard let access = try? ProjectLibraryModel.access(project) else { return ProjectGit.unavailable }
                defer { if access.1 { access.0.stopAccessingSecurityScopedResource() } }
                return await ProjectGit.inspect(access.0)
            }
            let result = await withTaskCancellationHandler {
                await inspection.value
            } onCancel: {
                inspection.cancel()
            }
            if !Task.isCancelled { git = result }
        }
    }

    private func repositoryTitle(_ state: ProjectGit.Repository) -> LocalizedStringKey {
        switch state {
        case .present: "Yes"
        case .absent: "No"
        case .unavailable: "Unavailable"
        }
    }

    private func worktreeTitle(_ state: ProjectGit.Worktree) -> LocalizedStringKey {
        switch state {
        case .clean: "Clean"
        case .modified: "Changes Present"
        case .unavailable: "Unavailable"
        }
    }
}
