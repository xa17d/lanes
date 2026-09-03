import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct BrowserSettingsSection: View {
    @AppStorage(BrowserPreference.defaultsKey) private var application = ""
    private let commonBrowsers = ["Google Chrome", "Safari", "Firefox"]

    var body: some View {
        Section("Browser") {
            Picker("Open web links in", selection: $application) {
                Text("Action defaults").tag("")
                Text("System default browser").tag("default")
                Divider()
                ForEach(commonBrowsers, id: \.self) { name in
                    Text(name).tag(name)
                }
                if !application.isEmpty && application != "default" && !commonBrowsers.contains(application) {
                    Text(application).tag(application)
                }
            }
            Button("Choose another browser...") { chooseBrowser() }
        }
    }

    private func chooseBrowser() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            application = url.deletingPathExtension().lastPathComponent
        }
    }
}
