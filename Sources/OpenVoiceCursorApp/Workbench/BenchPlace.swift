import CodingAgents
import SwiftUI

/// Where the workbench stands.
@MainActor final class BenchPlace: ObservableObject {
    enum Page: Equatable { case home, tasks, task(String), agents, agent(String), tools, tool(String), settings }
    enum Tab: String, CaseIterable { case commands = "Commands", prompts = "Prompts" }

    @Published var page = Page.home
    @Published var settings = SettingsPage.general
    @Published var tab = Tab.commands
    @Published var draft = ""
    @Published var filter: TaskFilter = .all
    @Published var search = ""
    /// The tab, the choice and the search of the Agents page.
    @Published var agent = AgentApp.codex
    @Published var agentFilter = AgentFilter.all
    @Published var agentSearch = ""
    /// The step of the setup that is open. It stays until the user presses its last button.
    @Published var setup: SetupStep?
    /// The user has closed the setup to look around. The next try to start anything opens it again.
    @Published var isSetupClosed = false

    /// A model that stopped working is being checked with what the user has just given.
    @Published var isFixing = false

    var title: String {
        switch page {
        case .home: return "Home"
        case .tasks, .task: return "Tasks"
        case .agents, .agent: return "Agents"
        case .tools, .tool: return "Tools"
        case .settings: return "Settings"
        }
    }

    func show(_ page: SettingsPage) { (settings, self.page) = (page, .settings) }
}
