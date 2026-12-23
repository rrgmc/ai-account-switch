import Testing
@testable import AccountSwitchCore

struct LinkKindTests {
    @Test(arguments: [
        ("claude://claude.ai/mcp-auth-callback", "connector sign-in", LinkGroup.signIn),
        ("claude://claude.ai/mcp-auth-callback/sdk?code=1&state=2", "connector sign-in", .signIn),
        ("claude://login/google-auth?code=1", "account sign-in", .signIn),
        ("claude://claude.ai/magic-link#abc", "account sign-in", .signIn),
        ("claude://claude.ai/sso-callback?x", "account sign-in", .signIn),
        ("claude://claude.ai/chat/123", "chat", .chats),
        ("claude://claude.ai/project/123", "project", .chats),
        ("claude://claude.ai/new?q=hello", "new chat", .chats),
        ("claude://claude.ai/epitaxy/local_1a-2b", "Claude Code session", .sessions),
        ("claude://claude.ai/code/session_1", "Claude Code session", .sessions),
        ("claude://code", "Claude Code session", .sessions),
        ("claude://code/new?folder=/x", "Claude Code session", .sessions),
        ("claude://resume?session=1", "Claude Code session", .sessions),
        ("claude://cowork/shared/1", "Cowork", .cowork),
        ("CLAUDE://claude.ai/chat/1", "chat", .chats),
    ])
    func recognizes(_ link: String, _ name: String, _ group: LinkGroup) {
        let kind = SupportedApp.claude.kind(of: RawLink(link))
        #expect(kind.name == name)
        #expect(kind.group == group)
    }

    @Test(arguments: [
        "claude://", "claude:", "claude:chat", "claude://claude.ai", "claude://claude.ai/", "claude://other/chat",
        "claude://claude.ai/chatter", "claude://claude.ai/magic-link2", "claude://login",
        "claude://claude.ai//chat/1", "claude://claude.ai:443/chat/1", "claude://me@claude.ai/chat/1",
        "claude://Claude.AI/chat/1", "other://threads/1",
    ])
    func anythingElseIsUnknown(_ link: String) {
        #expect(SupportedApp.claude.kind(of: RawLink(link)).group == .unknown)
    }

    /// The receiving app could read these as sign-in links.
    @Test(arguments: [
        "claude://claude.ai/chat/../magic-link#x", "claude://claude.ai/chat/%2e%2E/magic-link#x",
        "claude://claude.ai/chat/.%2e/magic-link", "claude://claude.ai/chat/..\\magic-link",
        "claude://claude.ai/chat/.\t./magic-link", "claude://claude.ai/chat/.\n./magic-link",
        "claude://claude.ai/chat%2F..%2Fmagic-link", "claude://claude.ai/chat/./1", "claude://claude.ai/chat/..",
        "claude://claude.ai/chat/1 ",
    ])
    func disguisedLinksAreUnknown(_ link: String) {
        #expect(SupportedApp.claude.kind(of: RawLink(link)).group == .unknown)
    }

    @Test func dotsInAQueryAreHarmless() {
        #expect(SupportedApp.claude.kind(of: RawLink("claude://code?folder=/a/../b")).group == .sessions)
    }

    @Test func onlySignInAndUnknownLinksAlwaysAsk() {
        #expect(LinkGroup.allCases.filter(\.alwaysAsks) == [.signIn, .unknown])
    }
}

struct RedactionTests {
    @Test(arguments: [
        ("claude://claude.ai/magic-link#\(fakeCode)", "account sign-in"),
        ("claude://claude.ai/chat/\(fakeCode)", "chat"),
        ("claude://claude.ai/\(fakeCode)?\(fakeCode)#\(fakeCode)", "claude://claude.ai"),
        ("claude://strange/\(fakeCode)", "claude://strange"),
        ("claude://\(fakeCode)@claude.ai/chat", "claude:"),
        ("claude://claude.ai:\(fakeCode)/chat", "claude://claude.ai"),
        ("claude:\(fakeCode)", "claude:"),
        ("claude://%\(fakeCode)/", "claude:"),
        ("\(fakeCode)", "claude link"),
    ])
    func showsTheKindOrTheSchemeAndHost(_ link: String, _ expected: String) {
        let redacted = SupportedApp.claude.redacted(RawLink(link))
        #expect(redacted == expected || (expected == "claude link" && redacted == "text that isn't a link"))
        #expect(!redacted.contains(fakeCode))
    }

    @Test func printingALinkNeverShowsIt() throws {
        let raw = RawLink("ai-account-switch://open/\(fakeCode)/claude://claude.ai/magic-link#\(fakeCode)")
        let link = try #require(AccountLink(raw))
        var list = WaitingList()
        let added = list.add(raw)
        let entry = try #require(added)
        var texts = ["\(raw)", String(reflecting: raw), "\(link)", String(reflecting: link)]
        texts += ["\([raw])", "\(Optional(link) as Any)", "\(entry)", "\(list)"]
        for value in [raw, link, entry, list] as [Any] {
            var text = ""
            dump(value, to: &text)
            texts.append(text)
        }
        for text in texts { #expect(!text.contains(fakeCode), "\(text.count) characters show the code") }
    }
}
