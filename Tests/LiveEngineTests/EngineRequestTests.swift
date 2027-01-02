import CoreGraphics
import Foundation
import Testing
import LiveExecution
import Providers
@testable import LiveEngine

struct EngineRequestTests {
    private func body(previous: String? = nil, change: (inout EngineDesktopRequest.Context) -> Void = { _ in }) throws -> [String: Any] {
        var context = EngineDesktopRequest.Context(request: "Open Notes", prior: [], results: [], notes: ["Total is 42"],
                                                   width: 1600, height: 900)
        change(&context)
        var options = EngineDesktopRequest.Options(model: "gpt-6.2-sol", tier: "fast")
        options.effort = "medium"
        options.previous = previous
        let text = try EngineDesktopRequest(context: context, overview: Data([1, 2, 3]), options: options).encoded(for: ResponseBranch())
        return try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private func words(_ body: [String: Any]) throws -> String {
        let input = try #require(body["input"] as? [[String: Any]])
        let content = try #require(input.last?["content"] as? [[String: Any]])
        return try #require(content.first?["text"] as? String)
    }

    @Test func sendsTheModelEffortAndTierTheUserChose() throws {
        let body = try body(previous: "resp_1")
        #expect(body["model"] as? String == "gpt-6.2-sol")
        #expect((body["reasoning"] as? [String: String]) == ["effort": "medium"])
        #expect(body["service_tier"] as? String == "fast")
        #expect(body["previous_response_id"] as? String == "resp_1")
        #expect(body["store"] as? Bool == false)
    }

    @Test func saysWhichNewsOfAgentsTheUserWasShown() throws {
        #expect(!(try words(body())).contains("News of coding agents"))
        let text = try words(body { $0.reminders = [EngineReminder(ref: "codex:1", title: "Fix", news: "finished", at: Date().addingTimeInterval(-20))] })
        #expect(text.contains("News of coding agents the user was shown (oldest first):\ncodex:1 “Fix” finished, 20 s ago\n"))
    }

    @Test func thinksHarderEachTimeTheModelGivesUp() {
        let offered: [ReasoningEffort] = [.noReasoning, .low, .medium, .high]
        #expect(EngineDesktop.effort("low", raised: 0, within: offered) == "low")
        #expect(EngineDesktop.effort("low", raised: 1, within: offered) == "medium")
        #expect(EngineDesktop.effort("low", raised: 2, within: offered) == "high")
        #expect(EngineDesktop.effort("high", raised: 2, within: offered) == "high")
        // A model that takes no such setting is never sent one.
        #expect(EngineDesktop.effort("default", raised: 2, within: [.automatic, .low]) == "default")
    }

    @Test func givingUpIsSentBackTwiceAndThenShown() {
        let desktop = EngineDesktop(provider: EngineProvider(ProviderConfig(model: "gpt-6.1-terra", apiKey: "test")), window: EngineWindow(),
                                    settings: EngineSettings(model: "gpt-6.1-terra", effort: "low"))
        #expect(desktop.sentBack())
        #expect(desktop.receipts.last?.contains("clearly different way") == true)
        #expect(desktop.sentBack())
        #expect(desktop.receipts.last?.hasPrefix("This is the last chance.") == true)
        #expect(desktop.effort == "high")
        #expect(!desktop.sentBack())
        #expect(desktop.receipts.count == 2)
        _ = desktop.beginTurn("Something else")
        #expect(desktop.effort == "low")
        #expect(desktop.sentBack())
    }

    /// It goes out before the user has asked for anything.
    @Test func theWarmUpHoldsNothingButTheInstructions() throws {
        var settings = EngineSettings(model: "gpt-6.1-terra", effort: "low")
        settings.instructions = "my own words"
        let text = try EngineDesktopRequest.warmUp(settings)
        let warm = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(warm["generate"] as? Bool == false)
        #expect((warm["input"] as? [Any])?.isEmpty == true)
        #expect(!text.contains("my own words"))
        let next = try body()
        #expect(warm["instructions"] as? String == next["instructions"] as? String)
        #expect(warm["service_tier"] as? String == next["service_tier"] as? String)
    }

    @Test func tellsWhatTheUserSetAndSelected() throws {
        let text = try words(body {
            $0.languages = ["Chinese", "English"]
            $0.saveFolder = URL(fileURLWithPath: "/tmp/kept")
            $0.preferences = "Answer briefly"
            $0.selection = "a selected line"
        })
        for line in ["Open Notes", "Languages the user speaks: Chinese, English", "Default save folder: /tmp/kept",
                     "User's custom instructions: Answer briefly", "1. Total is 42", "Answers read aloud: no", "Selected text: ```a selected line```", "Picture: 1600x900 pixels"] {
            #expect(text.contains(line))
        }
    }

    /// The model reads its commands only from this text, so every one the parser knows how to use must be in it, and
    /// nothing the host cannot do.
    @Test func thePromptOffersWhatTheHostCanDo() throws {
        let prompt = try #require(body()["instructions"] as? String)
        for name in ["click", "double", "context", "move", "drag", "hold", "release", "scroll", "key", "keys", "hotkey", "write",
                     "sleep", "wait", "observe", "inspect", "open", "apps", "display", "task", "title", "note", "recall", "circle",
                     "rect", "line", "arrow", "label", "clearAnnotations", "confirm", "done", "answer", "ask", "cancel", "hangup"] {
            #expect(prompt.contains("[\"\(name)\""), "\(name)")
        }
        for mark in ["{hotkeys}", "{returns}", "{ends}", "{background}"] { #expect(!prompt.contains(mark)) }
        for gone in ["delegate", "pageClick", "[\"page\"]"] { #expect(!prompt.contains(gone)) }
    }

    private func normalizedInstructions() throws -> String {
        let prompt = try #require(body()["instructions"] as? String)
        return prompt.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    @Test func instructionsRequireClarificationForAmbiguousTabTitles() throws {
        let text = try normalizedInstructions()
        #expect(text.contains("use only open tab titles"))
        #expect(text.contains("If more than one title fits, keep the current tab selected and ask which one before switching."))
    }

    @Test func instructionsLimitTabSwitchesToOpenTabs() throws {
        let text = try normalizedInstructions()
        #expect(text.contains("only select an existing tab in the current window"))
        #expect(text.contains("Never open, reopen or close tabs, navigate to another page or use browsing history"))
        #expect(text.contains("If no tab matches or the target disappears, keep the current tab selected"))
        #expect(text.contains("Use answer to report that the target is not open. This completes the request."))
    }

    @Test(arguments: [DesktopStep.ask("Which tab do you mean?"), .answer("That tab is not open.")])
    func streamedTabReplyEndsTheTurnWithoutInput(_ expected: DesktopStep) throws {
        var stream = DesktopLines()
        let line = expected.line
        let partial = try stream.read(String(line.dropLast()))
        #expect(partial.isEmpty)
        let steps = try stream.read(String(line.suffix(1)) + "\n")
        #expect(steps == [expected])
        let step = try #require(steps.first)
        #expect(!step.isInput)
        #expect(EnginePlans.ends(step))
    }

    @Test func findsSafariThoughItsLinkIsHidden() async throws {
        let apps = try await InstalledApplications.discover(additionalURLs: [])
        #expect(apps.contains { $0.bundleID == "com.apple.Safari" && $0.name == "Safari" })
    }

    @Test func picturePixelsMapOntoTheirDisplay() {
        let frame = DisplayComputer.Frame(display: CGRect(x: 1000, y: 200, width: 800, height: 450), pixels: CGSize(width: 1600, height: 900))
        #expect(frame.point(x: 800, y: 450) == CGPoint(x: 1400, y: 425))
        #expect(frame.point(x: 1600, y: 0) == nil)
        #expect(frame.point(x: -1, y: 0) == nil)
    }

    @Test func paceAndLimitsAreFixed() {
        #expect(EngineSettings.Pace.fast.interval == .zero)
        #expect(EngineSettings.Pace.slow.interval > EngineSettings.Pace.normal.interval)
    }
}
