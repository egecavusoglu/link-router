import XCTest
@testable import LinkRouterCore

final class RouterTests: XCTestCase {
    private func url(_ s: String) -> URL { URL(string: s)! }

    private let work = BrowserWindow(browser: .chrome, windowID: "1", givenName: "Work", title: "Linear",
                                     tabURLs: ["https://linear.app/acme/inbox"])
    private let home = BrowserWindow(browser: .chrome, windowID: "2", title: "News",
                                     tabURLs: ["https://news.ycombinator.com/"])
    private let incognito = BrowserWindow(browser: .chrome, windowID: "3", title: "Linear", isPrivate: true,
                                          tabURLs: ["https://linear.app/acme"])

    func testHostPatterns() {
        XCTAssertTrue(URLPattern.matches("github.com", url: url("https://github.com/a/b")))
        XCTAssertTrue(URLPattern.matches("github.com", url: url("https://gist.github.com/")))
        XCTAssertTrue(URLPattern.matches("https://GitHub.com/", url: url("https://github.com")))
        XCTAssertFalse(URLPattern.matches("github.com", url: url("https://notgithub.com/")))
        XCTAssertFalse(URLPattern.matches("github.com", url: url("https://evil.com/github.com")))
    }

    func testPathPatternsStopAtSegmentBoundary() {
        XCTAssertTrue(URLPattern.matches("github.com/acme", url: url("https://github.com/acme/app?x=1")))
        XCTAssertFalse(URLPattern.matches("github.com/acme", url: url("https://github.com/acmecorp")))
    }

    func testPortsAndWildcards() {
        XCTAssertTrue(URLPattern.matches("localhost:3000", url: url("http://localhost:3000/x")))
        XCTAssertFalse(URLPattern.matches("localhost:3000", url: url("http://localhost:4000/x")))
        XCTAssertTrue(URLPattern.matches("localhost", url: url("http://localhost:4000/x")))
        XCTAssertTrue(URLPattern.matches("*.notion.site/*", url: url("https://a.notion.site/page")))
        XCTAssertFalse(URLPattern.matches("*.notion.site/*", url: url("https://notion.so/page")))
    }

    func testRoutesToWindowWithTabAndSkipsIncognito() {
        let config = Config(rules: [Rule(urlPattern: "github.com", matchValue: "linear.app")])
        let decision = Router.decide(url: url("https://github.com/x"), sourceApp: nil, config: config,
                                     windows: [incognito, home, work])
        XCTAssertEqual(decision, .window(work))
    }

    func testRoutesByWindowNameAndSourceApp() {
        let rule = Rule(sourceApp: "com.tinyspeck.slackmacgap", match: .named, matchValue: "work")
        let config = Config(rules: [rule])
        let link = url("https://example.com")
        XCTAssertEqual(Router.decide(url: link, sourceApp: "com.tinyspeck.slackmacgap", config: config,
                                     windows: [home, work]), .window(work))
        XCTAssertEqual(Router.decide(url: link, sourceApp: "com.apple.mail", config: config,
                                     windows: [home, work]), .ask(missed: nil))
        XCTAssertEqual(Router.decide(url: link, sourceApp: "com.tinyspeck.slackmacgap", config: config,
                                     windows: [home]), .ask(missed: rule))
    }

    func testFirstEnabledCompleteRuleWinsThenFallback() {
        let config = Config(rules: [
            Rule(matchValue: "linear.app"),
            Rule(enabled: false, urlPattern: "a.com", match: .new),
            Rule(urlPattern: "a.com", browser: .safari, match: .front),
        ], fallback: .chromeFront)
        XCTAssertEqual(Router.decide(url: url("https://a.com"), sourceApp: nil, config: config, windows: []),
                       .front(.safari))
        XCTAssertEqual(Router.decide(url: url("https://b.com"), sourceApp: nil, config: config, windows: []),
                       .front(.chrome))
    }

    func testConfigRoundTrips() throws {
        let config = Config(rules: [Rule(urlPattern: "x.com", match: .new)], fallback: .safariFront)
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(Config.self, from: data), config)
    }
}
