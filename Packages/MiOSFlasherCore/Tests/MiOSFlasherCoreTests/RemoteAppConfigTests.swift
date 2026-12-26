import XCTest
@testable import MiOSFlasherCore

final class RemoteAppConfigTests: XCTestCase {
    func testParseServerConfig() {
        let json = """
        {"ok":true,"config":{"schemaVersion":1,
         "announcement":{"id":"n1","enabled":true,"title":"标题","message":"正文","buttonTitle":"好","showEveryLaunch":false},
         "market":{"endpoints":["https://market.example.com/","http://bad.example","https://market.kto.cc.cd"],
                   "submitEnabled":false,"notice":"横幅"},
         "updatedAt":"2026-12-27T00:00:00Z"}}
        """
        let config = RemoteAppConfig.parse(Data(json.utf8))
        XCTAssertEqual(config?.announcement.title, "标题")
        XCTAssertEqual(config?.announcement.showEveryLaunch, false)
        XCTAssertEqual(config?.market.submitEnabled, false)
        XCTAssertEqual(config?.market.notice, "横幅")
        // http 域名被过滤，种子域名兜底追加且去重
        XCTAssertEqual(config?.marketBaseURLs.first?.absoluteString,
                       "https://market.example.com")
        XCTAssertTrue(config?.marketBaseURLs.contains {
            $0.absoluteString == "https://ntm-theme-market.boos6.workers.dev"
        } == true)
    }

    func testParseFallbacks() {
        XCTAssertNil(RemoteAppConfig.parse(Data("not json".utf8)))
        let empty = RemoteAppConfig.parse(Data("{}".utf8))
        XCTAssertEqual(empty?.announcement.message, AntiResaleNotice.body)
        XCTAssertEqual(empty?.marketBaseURLs.first?.absoluteString,
                       "https://market.kto.cc.cd")
    }

    func testCacheRoundTrip() {
        var config = RemoteAppConfig.default
        config.announcement.message = "缓存文案"
        config.market.notice = "缓存横幅"
        let restored = config.cacheData().flatMap(RemoteAppConfig.parse)
        XCTAssertEqual(restored?.announcement.message, "缓存文案")
        XCTAssertEqual(restored?.market.notice, "缓存横幅")
    }
}
