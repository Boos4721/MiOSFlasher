import XCTest
@testable import MiOSFlasherCore

final class ThemeHealthMatrixTests: XCTestCase {
    private let thresholds = HealthCheckThresholds()

    private func vector(id: String = "v",
                        expectedModal: Int? = nil,
                        group: HealthMatrixVector.Group = .speed) -> HealthMatrixVector {
        HealthMatrixVector(id: id, group: group, title: "测试 \(id)",
                           expectedModalProgram: expectedModal)
    }

    private func stats(mad: Double, distinct: Double, decodable: Bool = true) -> HealthFrameStats {
        HealthFrameStats(width: 854, height: 480, luminanceMad: mad,
                         distinctColorRatio: distinct, meanLuminance: 40, decodable: decodable)
    }

    func testSharedMatrixJSONDecodesAllRequiredGroupsAndCounts() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repoRoot.appendingPathComponent("App/Resources/Simulator/health_matrix.json")
        let data = try Data(contentsOf: url)
        let vectors = try HealthMatrixCatalog.decode(data)
        XCTAssertEqual(vectors.count, 56)
        XCTAssertEqual(Set(vectors.map(\.id)).count, vectors.count, "vector IDs must be unique")

        let groups = Set(vectors.map(\.group))
        XCTAssertTrue(groups.contains(.battery))
        XCTAssertTrue(groups.contains(.speed))
        XCTAssertTrue(groups.contains(.gear))
        XCTAssertTrue(groups.contains(.weather))
        XCTAssertTrue(groups.contains(.dayNight))
        XCTAssertTrue(groups.contains(.signal))
        XCTAssertTrue(groups.contains(.charging))
        XCTAssertTrue(groups.contains(.call))
        XCTAssertTrue(groups.contains(.contact))
        XCTAssertTrue(groups.contains(.dock))

        // battery 0/20/100, speeds 0/42/88/120, gears P/A/E/D/S/R/H/X1/X2
        XCTAssertEqual(Set(vectors.filter { $0.group == .battery }.compactMap(\.battery)), [0, 20, 100])
        XCTAssertEqual(Set(vectors.filter { $0.group == .speed }.compactMap(\.speed)), [0, 42, 88, 120])
        XCTAssertEqual(Set(vectors.filter { $0.group == .gear }.compactMap(\.gear)), ["P", "A", "E", "D", "S", "R", "H", "X1", "X2"])
        // weather 1..18 valid + invalid extras
        let weatherValid = vectors.filter { $0.group == .weather && $0.weatherValid == true && ($0.weatherType ?? 0) >= 1 }
        XCTAssertEqual(Set(weatherValid.compactMap(\.weatherType)), Set(1...18))
        XCTAssertTrue(vectors.contains { $0.group == .weather && $0.weatherValid == false })
        // day/night
        XCTAssertEqual(Set(vectors.filter { $0.group == .dayNight }.compactMap(\.weatherFlag)), [0, 1])
        // signals
        XCTAssertTrue(vectors.contains { $0.turnLeft == true })
        XCTAssertTrue(vectors.contains { $0.turnRight == true })
        XCTAssertTrue(vectors.contains { $0.hazard == true })
        XCTAssertTrue(vectors.contains { $0.beamOn == true })
        XCTAssertTrue(vectors.contains { $0.absOn == true })
        XCTAssertTrue(vectors.contains { $0.lowBattery == true })
        // charging on/off
        XCTAssertEqual(Set(vectors.filter { $0.group == .charging }.compactMap(\.charging)), [false, true])
        // calls
        XCTAssertEqual(Set(vectors.filter { $0.group == .call }.compactMap(\.callState)), [1, 2])
        XCTAssertTrue(vectors.contains { $0.callElapsed == 65 })
        XCTAssertNotNil(vectors.first { $0.group == .contact }?.callContact)
        // dock pages + modal programs
        let docks = vectors.filter { $0.group == .dock }
        XCTAssertEqual(Set(docks.compactMap(\.dockPage)), ["home", "navigation", "music", "settings", "battery", "phone"])
        let modalByPage = Dictionary(uniqueKeysWithValues: docks.map { ($0.dockPage ?? "", $0.expectedModalProgram) })
        XCTAssertEqual(modalByPage["navigation"] ?? nil, ThemeSimulatorBridge.naviModalProgram)
        XCTAssertEqual(modalByPage["music"] ?? nil, ThemeSimulatorBridge.musicModalProgram)
        XCTAssertEqual(modalByPage["settings"] ?? nil, ThemeSimulatorBridge.settingsModalProgram)
        XCTAssertEqual(modalByPage["battery"] ?? nil, ThemeSimulatorBridge.batteryModalProgram)
        XCTAssertNil(modalByPage["home"] ?? nil)
        XCTAssertNil(modalByPage["phone"] ?? nil)
    }

    func testHealthMatrixConsumesSharedSettingsCatalog() throws {
        let catalog = try XCTUnwrap(HealthMatrixCatalog.loadSettingsCatalog())
        XCTAssertEqual(catalog.categories.count, 4)
        XCTAssertEqual(catalog.definitions.count, 20)
        XCTAssertEqual(catalog.definitions[14].title, "主题风格")
        XCTAssertEqual(catalog.definitions[16].title, "氮气触发延时")
        XCTAssertEqual(catalog.definitions[17].title, "背景风格")
        XCTAssertEqual(catalog.definitions[19].title, "退出设置")
        XCTAssertEqual(catalog.definitions.map(\.index), Array(0..<20))
    }

    func testVectorStateMappingLeavesDefaultsAndAppliesOverrides() {
        let def = vector(id: "speed_88")
        var state = def.simulatorState()
        XCTAssertEqual(state.speedKmh, 42)
        XCTAssertEqual(state.gear, .d)
        XCTAssertEqual(state.batteryPercent, 86)

        let overrides = HealthMatrixVector(id: "combo", group: .gear, title: "c",
                                            battery: 12, speed: 0, gear: "H", weatherType: 12,
                                            weatherValid: true, weatherFlag: 0, turnLeft: true,
                                            hazard: true, charging: false, callState: 2,
                                            callElapsed: 65, callContact: "张三",
                                            dockPage: "phone", frames: 6)
        state = overrides.simulatorState()
        XCTAssertEqual(state.batteryPercent, 12)
        XCTAssertEqual(state.speedKmh, 0)
        XCTAssertEqual(state.gear, .h)
        XCTAssertEqual(state.weatherType, 12)
        XCTAssertEqual(state.weatherFlag, 0)
        XCTAssertTrue(state.turnLeft)
        XCTAssertTrue(state.hazard)
        XCTAssertEqual(state.callState, 2)
        XCTAssertEqual(state.callElapsedSeconds, 65)
        XCTAssertEqual(state.callContact, "张三")
        XCTAssertEqual(state.dockPage, .phone)
        XCTAssertTrue(state.incomingCall)

        let gearR = HealthMatrixVector(id: "r", group: .gear, title: "R", gear: "R").simulatorState()
        XCTAssertEqual(gearR.gear, .r)
        let gearX2 = HealthMatrixVector(id: "x2", group: .gear, title: "X2", gear: "x2").simulatorState()
        XCTAssertEqual(gearX2.gear, .x2)
        XCTAssertEqual(HealthMatrixVector(id: "a", group: .gear, title: "A", gear: "A").simulatorState().gear, .a)
        XCTAssertEqual(HealthMatrixVector(id: "e", group: .gear, title: "E", gear: "e").simulatorState().gear, .e)
        XCTAssertEqual(HealthMatrixVector(id: "s", group: .gear, title: "S", gear: "S").simulatorState().gear, .s)
    }

    func testCleanRunPassesAllAndHasNoIssues() {
        let results = (0..<3).map { i in
            HealthVectorResult(vector: vector(id: "v\(i)"),
                               stats: stats(mad: 20, distinct: 0.4),
                               frameDataURL: "data:image/png;base64,AAA",
                               errorMessage: nil,
                               hasRequiredProgram: nil,
                               durationMs: 120)
        }
        let report = HealthMatrixEvaluator.evaluate(results: results, thresholds: thresholds)
        XCTAssertEqual(report.total, 3)
        XCTAssertEqual(report.passed, 3)
        XCTAssertTrue(report.isClean)
        XCTAssertTrue(report.findings.isEmpty)
        XCTAssertEqual(report.durationMs, 360, accuracy: 0.001)
        XCTAssertTrue(report.summaryText.contains("通过 3 项"))
        XCTAssertTrue(report.summaryText.contains("不会阻止导入/刷写"))
    }

    func testJSErrorMarksVectorFailedWithFinding() {
        let result = HealthVectorResult(vector: vector(id: "js"),
                                        stats: stats(mad: 20, distinct: 0.4),
                                        frameDataURL: nil,
                                        errorMessage: "TypeError: undefined is not a function",
                                        hasRequiredProgram: nil,
                                        durationMs: 50)
        let report = HealthMatrixEvaluator.evaluate(results: [result], thresholds: thresholds)
        XCTAssertEqual(report.passed, 0)
        XCTAssertEqual(report.findings.count, 1)
        XCTAssertEqual(report.findings[0].issue, .jsError)
        XCTAssertEqual(report.findings[0].detail, "TypeError: undefined is not a function")
        XCTAssertTrue(report.findings[0].issue.isWarningOnly)
    }

    func testBlankFrameDetectedViaUniformSyntheticFrames() {
        // Uniform black frame 854x480 RGBA.
        let pixels = [UInt8](repeating: 0, count: 854 * 480 * 4)
        let blank = HealthMatrixEvaluator.statsFromRGBA(pixels, width: 854, height: 480, sampleStep: 8)
        XCTAssertTrue(blank.decodable)
        XCTAssertLessThan(blank.luminanceMad, 0.01)
        XCTAssertEqual(blank.distinctColorRatio, 1.0 / 256.0, accuracy: 0.004, "one uniform color among samples")

        let blankResult = HealthVectorResult(vector: vector(id: "blank"),
                                             stats: blank,
                                             frameDataURL: "data:image/png;base64,AAAA",
                                             errorMessage: nil,
                                             hasRequiredProgram: nil,
                                             durationMs: 100)
        let report = HealthMatrixEvaluator.evaluate(results: [blankResult], thresholds: thresholds)
        XCTAssertEqual(report.findings.map(\.issue), [.blankFrame])
        XCTAssertEqual(report.passed, 0)

        // Single flat color (not black) is also blank by the MAD heuristic.
        let gray = [UInt8](repeating: 128, count: 16 * 16 * 4)
        let grayStats = HealthMatrixEvaluator.statsFromRGBA(gray, width: 16, height: 16, sampleStep: 1)
        XCTAssertLessThan(grayStats.luminanceMad, 0.01)
        XCTAssertLessThan(grayStats.distinctColorRatio, 0.01)
    }

    func testRichSyntheticFrameIsNotBlank() {
        // Half black, half white with a colored pixel block -> high MAD & colors.
        let w = 32, h = 32
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let o = (y * w + x) * 4
                if x >= w / 2 {
                    pixels[o] = 250; pixels[o + 1] = 120; pixels[o + 2] = 20; pixels[o + 3] = 255
                } else if y % 4 == 0 {
                    pixels[o] = 40; pixels[o + 1] = 200; pixels[o + 2] = 220; pixels[o + 3] = 255
                } else {
                    pixels[o + 3] = 255
                }
            }
        }
        let rich = HealthMatrixEvaluator.statsFromRGBA(pixels, width: w, height: h, sampleStep: 1)
        XCTAssertTrue(rich.decodable)
        XCTAssertGreaterThan(rich.luminanceMad, 30)
        XCTAssertGreaterThan(rich.distinctColorRatio, 0.002)
        let result = HealthVectorResult(vector: vector(id: "rich"),
                                        stats: rich,
                                        frameDataURL: "data:image/png;base64,AAAA",
                                        errorMessage: nil,
                                        hasRequiredProgram: nil,
                                        durationMs: 100)
        let report = HealthMatrixEvaluator.evaluate(results: [result], thresholds: thresholds)
        XCTAssertTrue(report.isClean, "rich frame should pass: \(report.findings)")
        XCTAssertEqual(report.passed, 1)

        // Invalid pixel buffer is undecodable -> frameCaptureFailed.
        let badStats = HealthMatrixEvaluator.statsFromRGBA([1, 2, 3], width: 854, height: 480)
        XCTAssertFalse(badStats.decodable)
    }

    func testMissingModalProgramFlagged() {
        let dockVector = HealthMatrixVector(id: "dock_navi", group: .dock, title: "导航页",
                                            dockPage: "navigation",
                                            expectedModalProgram: ThemeSimulatorBridge.naviModalProgram)
        let missing = HealthVectorResult(vector: dockVector,
                                         stats: stats(mad: 20, distinct: 0.4),
                                         frameDataURL: "data:image/png;base64,AAAA",
                                         errorMessage: nil,
                                         hasRequiredProgram: false,
                                         durationMs: 90)
        let report = HealthMatrixEvaluator.evaluate(results: [missing], thresholds: thresholds)
        XCTAssertEqual(report.findings.map(\.issue), [.missingModal])
        XCTAssertTrue(report.findings[0].detail.contains("PROG 7"))

        let present = HealthVectorResult(vector: dockVector,
                                         stats: stats(mad: 20, distinct: 0.4),
                                         frameDataURL: "data:image/png;base64,AAAA",
                                         errorMessage: nil,
                                         hasRequiredProgram: true,
                                         durationMs: 90)
        XCTAssertTrue(HealthMatrixEvaluator.evaluate(results: [present], thresholds: thresholds).isClean)
    }

    func testFrameTimeOutlierFlaggedAboveThreshold() {
        let slow = HealthVectorResult(vector: vector(id: "slow"),
                                      stats: stats(mad: 20, distinct: 0.4),
                                      frameDataURL: nil,
                                      errorMessage: nil,
                                      hasRequiredProgram: nil,
                                      durationMs: 950)
        let report = HealthMatrixEvaluator.evaluate(results: [slow], thresholds: thresholds)
        XCTAssertEqual(report.findings.map(\.issue), [.frameTimeOutlier])
        XCTAssertTrue(report.findings[0].detail.contains("950 ms"))
        XCTAssertEqual(report.findings[0].durationMs ?? 0, 950, accuracy: 0.001)

        let atThreshold = HealthVectorResult(vector: vector(id: "edge"),
                                             stats: stats(mad: 20, distinct: 0.4),
                                             frameDataURL: nil,
                                             errorMessage: nil,
                                             hasRequiredProgram: nil,
                                             durationMs: 400)
        XCTAssertTrue(HealthMatrixEvaluator.evaluate(results: [atThreshold], thresholds: thresholds).isClean,
                      "400 ms is not an outlier (strictly greater)")
    }

    func testUndecodableAndMissingFrameCaptureReportFindings() {
        let undecodable = HealthVectorResult(vector: vector(id: "u"),
                                             stats: .undecodable,
                                             frameDataURL: nil,
                                             errorMessage: nil,
                                             hasRequiredProgram: nil,
                                             durationMs: 80)
        let noFrame = HealthVectorResult(vector: vector(id: "n"),
                                         stats: nil,
                                         frameDataURL: nil,
                                         errorMessage: nil,
                                         hasRequiredProgram: nil,
                                         durationMs: 80)
        let report = HealthMatrixEvaluator.evaluate(results: [undecodable, noFrame], thresholds: thresholds)
        XCTAssertEqual(Set(report.findings.map(\.issue)), [.frameCaptureFailed])
        XCTAssertEqual(report.findings.count, 2)
        XCTAssertEqual(report.passed, 0)
    }

    func testMultipleIssuesOnOneVectorAllRecordedAndGrouped() {
        let slowBlankWithError = HealthVectorResult(vector: vector(id: "multi", expectedModal: 9, group: .dock),
                                                    stats: stats(mad: 0.1, distinct: 0.0),
                                                    frameDataURL: "data:image/png;base64,AAAA",
                                                    errorMessage: "boom",
                                                    hasRequiredProgram: false,
                                                    durationMs: 700)
        let ok = HealthVectorResult(vector: vector(id: "ok"),
                                    stats: stats(mad: 20, distinct: 0.4),
                                    frameDataURL: nil,
                                    errorMessage: nil,
                                    hasRequiredProgram: nil,
                                    durationMs: 100)
        let report = HealthMatrixEvaluator.evaluate(results: [slowBlankWithError, ok], thresholds: thresholds)
        XCTAssertEqual(report.total, 2)
        XCTAssertEqual(report.passed, 1)
        XCTAssertEqual(Set(report.findings.map(\.issue)),
                       [.jsError, .blankFrame, .missingModal, .frameTimeOutlier])
        XCTAssertEqual(report.failedVectorIDs, ["multi"])
        XCTAssertEqual(report.issueGroups["multi"]?.count, 4)
        XCTAssertEqual(report.findings.count, 4)
    }
}
