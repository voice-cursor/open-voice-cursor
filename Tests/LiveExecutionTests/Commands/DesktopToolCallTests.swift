import Testing
@testable import LiveExecution

/// The reply forms local models slip into, read as the command they say and never as another.
struct DesktopToolCallTests {
    private func read(_ text: String, isLocal: Bool = true) throws -> (lines: [String], unread: Int) {
        var lines = DesktopLines(skipsWrapping: isLocal)
        let steps = try lines.read(text + "\n")
        return (steps.map { String(describing: $0) }, lines.takeUnread().count)
    }

    private func plain(_ line: String) throws -> [String] { try read(line, isLocal: false).lines }

    @Test(arguments: [
        #"["click",[500,986]]"#,
        #"<tool_call>{"name":"click","arguments":{"y":986,"x":500}}</tool_call>"#,
        #"<tool_call>{"name":"click","arguments":{"point":[500,986]}}</tool_call>"#,
        "<tool_call>\n<function=click>\n<parameter=point>[500, 986]</parameter>\n</function>\n</tool_call>",
        "<tool_call><function=click><parameter=x>500</parameter><parameter=y>\n986\n</parameter></function></tool_call>"
    ]) func aClick(_ text: String) throws {
        let read = try read(text)
        #expect(read.lines == (try plain(#"["click",500,986]"#)))
        #expect(read.unread == 0)
    }

    @Test func severalCommandsOnOneLine() throws {
        let read = try read(#"["display",1] ["move",[50,100]]  ["write","a ] [ \" b"]["click",50,100]"#)
        #expect(read.lines == (try plain("[\"display\",1]\n[\"move\",50,100]\n" + #"["write","a ] [ \" b"]"# + "\n[\"click\",50,100]")))
        #expect(read.lines.count == 4)
        #expect(read.unread == 0)
    }

    @Test func textThatLooksLikeANumber() throws {
        #expect(try read("<tool_call><function=write><parameter=text>42</parameter></function></tool_call>").lines == plain(#"["write","42"]"#))
    }

    @Test(arguments: [
        #"["click",[500]]"#,
        #"["move",50,100] ["format_disk",50,100]"#,
        #"["move",50,100] then ["click",50,100]"#,
        #"["move",50,100] ["click",50"#,
        #"["move",50,100] ["click",50,100]]"#,
        #"<tool_call>{"name":"click","arguments":{"x":500}}</tool_call>"#,
        #"<tool_call>{"name":"click","arguments":{"x":1,"y":2,"label":"b"}}</tool_call>"#,
        #"<tool_call>{"name":"format_disk","arguments":{"x":1,"y":2}}</tool_call>"#,
        "<tool_call><function=click><parameter=x>1</parameter></function><function=click><parameter=y>2</parameter></function></tool_call>",
        #"<tool_call>{"name":"done"}</tool_call><tool_call>{"name":"done"}</tool_call>"#
    ]) func whatIsInDoubtIsRefused(_ text: String) throws {
        let read = try read(text)
        #expect(read.lines.isEmpty)
        #expect(read.unread == 1)
    }

    @Test func onlyWhereRepliesAreWrapped() throws {
        #expect(try read(#"["click",[500,986]]"#, isLocal: false).lines.isEmpty)
        #expect(try read(#"["move",50,100] ["click",50,100]"#, isLocal: false).lines.isEmpty)
    }
}
