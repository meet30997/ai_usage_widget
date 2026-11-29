import XCTest
@testable import AIUsageWidget

final class UsageManagerTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    func testCombinedPointsCoverFourteenDaysEndingToday() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-07-19T12:00:00Z"))
        let points = UsageManager.computeCombinedPoints(
            claude: ClaudeUsageData(),
            codex: CodexUsageData(),
            now: now,
            calendar: utcCalendar
        )

        XCTAssertEqual(points.count, 14)
        XCTAssertEqual(points.first?.date, "2026-07-06")
        XCTAssertEqual(points.last?.date, "2026-07-19")
    }

    func testCombinedPointsAggregateDuplicateDatesAndIgnoreFutureWindowShift() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-07-19T12:00:00Z"))
        var claude = ClaudeUsageData()
        claude.dailyModelTokens = [
            ClaudeDailyModelTokens(date: "2026-07-19", tokensByModel: ["a": 10]),
            ClaudeDailyModelTokens(date: "2026-07-19", tokensByModel: ["b": 15]),
            ClaudeDailyModelTokens(date: "2099-01-01", tokensByModel: ["future": 99])
        ]
        var codex = CodexUsageData()
        codex.dailyUsage = [
            CodexDailyUsage(date: "2026-07-19", sessionCount: 1, tokensUsed: 20),
            CodexDailyUsage(date: "2026-07-19", sessionCount: 2, tokensUsed: 30)
        ]

        let points = UsageManager.computeCombinedPoints(
            claude: claude,
            codex: codex,
            now: now,
            calendar: utcCalendar
        )

        XCTAssertEqual(points.last?.date, "2026-07-19")
        XCTAssertEqual(points.last?.claudeTokens, 25)
        XCTAssertEqual(points.last?.codexTokens, 50)
        XCTAssertEqual(points.last?.codexSessions, 3)
    }

    func testTodayUsageRequiresAnExactDateMatch() {
        var codex = CodexUsageData()
        codex.dailyUsage = [
            CodexDailyUsage(date: "2099-01-01", sessionCount: 1, tokensUsed: 100)
        ]

        XCTAssertNil(codex.todayUsage)
        XCTAssertEqual(codex.todayTokens, 0)
    }

    func testApplyResetCreditsParsesAvailableCreditsWithSequentialIndices() {
        let samplePayload: [String: Any] = [
            "availableCount": 2,
            "credits": [
                [
                    "id": "c1",
                    "status": "used",
                    "title": "Used reset"
                ],
                [
                    "id": "c2",
                    "status": "AVAILABLE",
                    "expiresAt": 1785529424.0,
                    "title": "Full reset"
                ],
                [
                    "id": "c3",
                    "status": "available",
                    "expiresAt": 1786557880.0,
                    "title": "Bonus reset"
                ]
            ]
        ]

        var data = CodexUsageData()
        CodexDataReader.shared.applyResetCredits(samplePayload, to: &data)

        XCTAssertEqual(data.availableResetCreditsCount, 2)
        XCTAssertEqual(data.availableResetsCount, 2)
        XCTAssertTrue(data.hasResetsAvailable)
        XCTAssertEqual(data.resets.count, 2)
        XCTAssertEqual(data.resets[0].index, 1)
        XCTAssertEqual(data.resets[0].name, "Full reset")
        XCTAssertEqual(data.resets[1].index, 2)
        XCTAssertEqual(data.resets[1].name, "Bonus reset")
    }

    func testApplyRateLimitsMapsCurrentCodexWindowsByDuration() {
        let samplePayload: [String: Any] = [
            "primary": [
                "usedPercent": 47,
                "windowDurationMins": 300,
                "resetsAt": 1_788_691_661
            ],
            "secondary": [
                "usedPercent": 28,
                "windowDurationMins": 10_080,
                "resetsAt": 1_788_768_725
            ]
        ]

        var data = CodexUsageData()
        CodexDataReader.shared.applyRateLimits(samplePayload, to: &data)

        XCTAssertEqual(data.fiveHourLimitUsedPct, 47)
        XCTAssertEqual(data.weeklyLimitUsedPct, 28)
        XCTAssertFalse(data.fiveHourLimitResetText.isEmpty)
        XCTAssertFalse(data.weeklyLimitResetText.isEmpty)
    }

    func testApplyRateLimitsSupportsSessionLogFieldNames() {
        let samplePayload: [String: Any] = [
            "primary": [
                "used_percent": 12.5,
                "window_minutes": 300,
                "resets_at": 1_788_691_661
            ],
            "secondary": [
                "used_percent": 63.5,
                "window_minutes": 10_080,
                "resets_at": 1_788_768_725
            ]
        ]

        var data = CodexUsageData()
        CodexDataReader.shared.applyRateLimits(samplePayload, to: &data)

        XCTAssertEqual(data.fiveHourLimitUsedPct, 12.5)
        XCTAssertEqual(data.weeklyLimitUsedPct, 63.5)
    }

    func testRateLimitDurationOverridesPrimarySecondaryPosition() {
        let samplePayload: [String: Any] = [
            "primary": [
                "usedPercent": 70,
                "windowDurationMins": 10_080
            ],
            "secondary": [
                "usedPercent": 20,
                "windowDurationMins": 300
            ]
        ]

        var data = CodexUsageData()
        CodexDataReader.shared.applyRateLimits(samplePayload, to: &data)

        XCTAssertEqual(data.fiveHourLimitUsedPct, 20)
        XCTAssertEqual(data.weeklyLimitUsedPct, 70)
    }

    func testMenuBarUsesWeeklyPercentUsedForBothProviders() {
        var claude = ClaudeUsageData()
        claude.hasLiveStatus = true
        claude.sessionUsedPct = 81
        claude.weekAllModelsPct = 36

        var codex = CodexUsageData()
        codex.fiveHourLimitUsedPct = 74
        codex.weeklyLimitUsedPct = 29

        XCTAssertEqual(UsageManager.claudeWeeklyMenuBarText(for: claude), "36%")
        XCTAssertEqual(UsageManager.codexWeeklyMenuBarText(for: codex), "29%")
    }

    func testClaudeMenuBarShowsExpiredOnlyWhenSignedOut() {
        var claude = ClaudeUsageData()
        claude.modelUsage = [ClaudeModelDetail(modelName: "m", inputTokens: 10, outputTokens: 10, cacheReadInputTokens: 0, cacheCreationInputTokens: 0)]

        claude.liveIssue = .unavailable
        XCTAssertNil(UsageManager.claudeWeeklyMenuBarText(for: claude))

        claude.liveIssue = .signedOut
        XCTAssertEqual(UsageManager.claudeWeeklyMenuBarText(for: claude), "Expired")
    }

    func testClaudeSnapshotCarriesOverOnTransientFailureOnly() {
        var previous = ClaudeUsageData()
        previous.hasLiveStatus = true
        previous.weekAllModelsPct = 42
        previous.sessionUsedPct = 12

        var flaky = ClaudeUsageData()
        flaky.liveIssue = .unavailable
        let merged = UsageManager.mergeClaudeSnapshot(new: flaky, previous: previous)
        XCTAssertTrue(merged.hasLiveStatus)
        XCTAssertTrue(merged.isStaleSnapshot)
        XCTAssertEqual(merged.weekAllModelsPct, 42)
        XCTAssertEqual(UsageManager.claudeWeeklyMenuBarText(for: merged), "42%")

        var signedOut = ClaudeUsageData()
        signedOut.liveIssue = .signedOut
        let notMerged = UsageManager.mergeClaudeSnapshot(new: signedOut, previous: previous)
        XCTAssertFalse(notMerged.hasLiveStatus)
        XCTAssertEqual(UsageManager.claudeWeeklyMenuBarText(for: notMerged), "Expired")
    }

    func testClaudeAuthFailureDetection() {
        XCTAssertTrue(ClaudeDataReader.isAuthFailure("Not logged in · Please run /login"))
        XCTAssertTrue(ClaudeDataReader.isAuthFailure(#"{"is_error":true,"result":"OAuth token has expired. Please obtain a new token or refresh your existing token."}"#))
        XCTAssertTrue(ClaudeDataReader.isAuthFailure("Invalid API key · Please run /login"))
        XCTAssertFalse(ClaudeDataReader.isAuthFailure("API Error: Connection error."))
        XCTAssertFalse(ClaudeDataReader.isAuthFailure(""))
    }

    func testClaudeUsageOmitsModelSpecificLimitWhenAbsentAndParsesWhenPresent() {
        let withoutModelLimit = """
        You are currently using your subscription to power your Claude Code usage

        Current session: 6% used · resets Nov 20 at 1:10pm (Asia/Calcutta)
        Current week (all models): 1% used · resets Nov 27 at 6:30am (Asia/Calcutta)
        """
        var noModelData = ClaudeUsageData()
        ClaudeDataReader.shared.parseUsageText(withoutModelLimit, into: &noModelData)
        XCTAssertTrue(noModelData.hasLiveStatus)
        XCTAssertEqual(noModelData.sessionUsedPct, 6)
        XCTAssertEqual(noModelData.weekAllModelsPct, 1)
        XCTAssertTrue(noModelData.weekModelLimits.isEmpty)

        let withModelLimits = """
        Current session: 18% used · resets Nov 20 at 3:00pm
        Current week (all models): 12% used · resets Nov 27 at 6:30am
        Current week (Sonnet only): 24% used · resets Nov 27 at 6:30am
        Current week (Opus): 5% used · resets Nov 27 at 6:30am
        """
        var withModelData = ClaudeUsageData()
        ClaudeDataReader.shared.parseUsageText(withModelLimits, into: &withModelData)
        XCTAssertTrue(withModelData.hasLiveStatus)
        XCTAssertEqual(withModelData.weekModelLimits.count, 2)
        XCTAssertEqual(withModelData.weekModelLimits[0], ClaudeModelWeeklyLimit(
            label: "Sonnet only",
            usedPct: 24,
            resetText: "Nov 27 at 6:30am"
        ))
        XCTAssertEqual(withModelData.weekModelLimits[1], ClaudeModelWeeklyLimit(
            label: "Opus",
            usedPct: 5,
            resetText: "Nov 27 at 6:30am"
        ))
    }

    func testTodayTokensMenuBarTextHidesLoneZero() {
        XCTAssertNil(UsageManager.todayTokensMenuBarText(total: 0, showTodayTokens: true, showQuota: true))
        XCTAssertEqual(UsageManager.todayTokensMenuBarText(total: 0, showTodayTokens: true, showQuota: false), "0")
        XCTAssertEqual(UsageManager.todayTokensMenuBarText(total: 46_279, showTodayTokens: true, showQuota: true), "46.3K")
        XCTAssertNil(UsageManager.todayTokensMenuBarText(total: 46_279, showTodayTokens: false, showQuota: true))
    }

    func testAntigravityQuotaSummaryMapsFamiliesAndCadences() {
        let payload: [String: Any] = [
            "response": [
                "groups": [
                    [
                        "displayName": "Gemini Models",
                        "buckets": [
                            ["bucketId": "five_hour", "remainingFraction": 0.65, "resetTime": "2026-09-20T12:00:00Z"],
                            ["bucketId": "weekly", "remainingFraction": 0.25, "description": "resets Sunday"]
                        ]
                    ],
                    [
                        "displayName": "Claude and GPT models",
                        "buckets": [
                            ["displayName": "Weekly limit", "remainingFraction": 0.50]
                        ]
                    ]
                ]
            ]
        ]

        var data = AntigravityUsageData()
        XCTAssertTrue(AntigravityDataReader.shared.applyQuotaSummary(payload, source: "fixture", to: &data))
        XCTAssertTrue(data.hasLiveStatus)
        XCTAssertEqual(data.quotaWindows.count, 3)
        XCTAssertEqual(data.weeklyUsedPercent, 75)
        XCTAssertEqual(UsageManager.antigravityWeeklyMenuBarText(for: data), "75%")
        XCTAssertTrue(data.quotaWindows.contains { $0.family == "Claude + GPT" && $0.cadence == .weekly })
        XCTAssertEqual(data.quotaWindows.first { $0.family == "Gemini" && $0.cadence == .weekly }?.remainingPercent, 25)
        XCTAssertEqual(data.quotaWindows.first { $0.family == "Gemini" && $0.cadence == .fiveHour }?.remainingPercent, 65)
    }

    func testAntigravityCLIQuotaKeepsDistinctGeminiSubgroupsSeparate() {
        let json = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {"id": "gemini-weekly", "name": "Weekly Limit Remaining", "window": "weekly", "remaining_fraction": 0.7731, "reset_time": "2026-11-26T14:11:32Z"},
                    {"id": "gemini-5h", "name": "Five Hour Limit Remaining", "window": "5h", "remaining_fraction": 0.9662, "reset_time": "2026-11-20T08:00:37Z"}
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "buckets": [
                    {"id": "3p-weekly", "name": "Weekly Limit Remaining", "window": "weekly", "remaining_fraction": 1, "reset_time": "2026-11-27T03:36:08Z"},
                    {"id": "3p-5h", "name": "Five Hour Limit Remaining", "window": "5h", "remaining_fraction": 1, "reset_time": "2026-11-20T08:36:08Z"}
                  ]
                },
                {
                  "name": "Gemini 4 Argon",
                  "buckets": [
                    {"id": "gemini-argon-wtu-weekly", "name": "Gemini 4 Argon Weekly Limit", "window": "weekly", "remaining_fraction": 0.87, "reset_time": "2026-11-26T15:44:06Z"}
                  ]
                }
              ]
            }
          }
        }
        """

        var data = AntigravityUsageData()
        XCTAssertTrue(AntigravityDataReader.shared.parseCLIQuota(json, to: &data))
        XCTAssertEqual(data.quotaWindows.count, 5)
        XCTAssertEqual(Set(data.quotaWindows.map(\.id)).count, 5)
        let geminiWeekly = data.quotaWindows.first { $0.family == "Gemini" && $0.cadence == .weekly }
        let argonWeekly = data.quotaWindows.first { $0.family == "Gemini 4 Argon" && $0.cadence == .weekly }
        XCTAssertEqual(geminiWeekly?.remainingPercent ?? -1, 77.31, accuracy: 0.01)
        XCTAssertEqual(argonWeekly?.remainingPercent ?? -1, 87.0, accuracy: 0.01)
        XCTAssertEqual(UsageManager.antigravityWeeklyMenuBarText(for: data), "23%")
    }

    func testAntigravityMenuBarRequiresFreshWeeklyQuota() {
        var data = AntigravityUsageData()
        data.quotaWindows = [
            AntigravityQuotaWindow(family: "Gemini", cadence: .fiveHour, remainingPercent: 20, resetText: "")
        ]
        data.hasLiveStatus = true
        XCTAssertNil(UsageManager.antigravityWeeklyMenuBarText(for: data))

        data.quotaWindows.append(
            AntigravityQuotaWindow(family: "Gemini", cadence: .weekly, remainingPercent: 57.6, resetText: "")
        )
        XCTAssertEqual(UsageManager.antigravityWeeklyMenuBarText(for: data), "42%")
        data.hasLiveStatus = false
        XCTAssertNil(UsageManager.antigravityWeeklyMenuBarText(for: data))
    }

    func testAntigravityMenuBarUsesGeminiWeeklyInsteadOfClaudeLimit() {
        var data = AntigravityUsageData()
        data.hasLiveStatus = true
        data.quotaWindows = [
            AntigravityQuotaWindow(family: "Claude + GPT", cadence: .weekly, remainingPercent: 10, resetText: ""),
            AntigravityQuotaWindow(family: "Gemini", cadence: .weekly, remainingPercent: 77.31, resetText: ""),
            AntigravityQuotaWindow(family: "Gemini 4 Argon", cadence: .weekly, remainingPercent: 40, resetText: "")
        ]

        XCTAssertEqual(data.weeklyUsedPercent ?? -1, 22.69, accuracy: 0.01)
        XCTAssertEqual(UsageManager.antigravityWeeklyMenuBarText(for: data), "23%")

        // Never fall back to Claude + GPT when Gemini weekly is absent.
        data.quotaWindows = [
            AntigravityQuotaWindow(family: "Claude + GPT", cadence: .weekly, remainingPercent: 10, resetText: "")
        ]
        XCTAssertNil(data.weeklyUsedPercent)
        XCTAssertNil(UsageManager.antigravityWeeklyMenuBarText(for: data))
    }

    func testAntigravitySnapshotSurvivesConsecutiveFailuresUntilRecovery() {
        var live = AntigravityUsageData()
        live.hasLiveStatus = true
        live.liveSource = "agy CLI"
        live.quotaFetchedAt = Date(timeIntervalSince1970: 100)
        live.quotaWindows = [
            AntigravityQuotaWindow(family: "Gemini", cadence: .weekly, remainingPercent: 65, resetText: "resets Sunday")
        ]

        var failed = AntigravityUsageData()
        failed.liveError = "CLI request timed out"
        let firstFailure = UsageManager.mergeAntigravitySnapshot(new: failed, previous: live)
        failed.liveError = "CLI returned no quotas"
        failed.totalTokens = 200
        let secondFailure = UsageManager.mergeAntigravitySnapshot(new: failed, previous: firstFailure)

        XCTAssertFalse(secondFailure.hasLiveStatus)
        XCTAssertEqual(secondFailure.quotaWindows, live.quotaWindows)
        XCTAssertEqual(secondFailure.quotaFetchedAt, live.quotaFetchedAt)
        XCTAssertEqual(secondFailure.liveSource, "agy CLI")
        XCTAssertEqual(secondFailure.liveError, "CLI returned no quotas")
        XCTAssertEqual(secondFailure.totalTokens, 200)
        XCTAssertNil(UsageManager.antigravityWeeklyMenuBarText(for: secondFailure))

        var recovered = live
        recovered.quotaFetchedAt = Date(timeIntervalSince1970: 200)
        recovered.quotaWindows = [
            AntigravityQuotaWindow(family: "Gemini", cadence: .weekly, remainingPercent: 50, resetText: "resets Sunday")
        ]
        let merged = UsageManager.mergeAntigravitySnapshot(new: recovered, previous: secondFailure)
        XCTAssertTrue(merged.hasLiveStatus)
        XCTAssertEqual(merged.quotaWindows, recovered.quotaWindows)
        XCTAssertEqual(merged.quotaFetchedAt, recovered.quotaFetchedAt)
        XCTAssertEqual(UsageManager.antigravityWeeklyMenuBarText(for: merged), "50%")
    }

    func testCombinedPointsIncludeAntigravityUsage() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-07-19T12:00:00Z"))
        var antigravity = AntigravityUsageData()
        antigravity.dailyUsage = [
            AntigravityDailyUsage(date: "2026-07-19", sessionCount: 2, tokensUsed: 123)
        ]
        let points = UsageManager.computeCombinedPoints(
            claude: ClaudeUsageData(),
            codex: CodexUsageData(),
            antigravity: antigravity,
            now: now,
            calendar: utcCalendar
        )

        XCTAssertEqual(points.last?.antigravityTokens, 123)
        XCTAssertEqual(points.last?.antigravitySessions, 2)
        XCTAssertEqual(points.last?.totalTokens, 123)
    }

    func testAntigravityLocalIntegrationWhenRequested() throws {
        guard ProcessInfo.processInfo.environment["ANTIGRAVITY_INTEGRATION"] == "1" else {
            throw XCTSkip("Set ANTIGRAVITY_INTEGRATION=1 while Antigravity is running")
        }
        let data = AntigravityDataReader.shared.fetchUsageData()
        XCTAssertTrue(data.hasLiveStatus, data.liveError)
        XCTAssertEqual(data.liveSource, "agy CLI")
        XCTAssertFalse(data.quotaWindows.isEmpty)
        XCTAssertTrue(data.quotaWindows.contains { $0.cadence == .weekly })
        XCTAssertTrue(data.quotaWindows.contains { $0.cadence == .fiveHour })
        XCTAssertGreaterThan(data.totalTokens, 0, data.historyDiagnostic)
        XCTAssertFalse(data.modelUsage.isEmpty, data.historyDiagnostic)
        let recentCutoff = Calendar.current.date(byAdding: .day, value: -14, to: Date())!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        XCTAssertTrue(
            data.dailyUsage.contains { item in
                guard let date = formatter.date(from: item.date) else { return false }
                return date >= recentCutoff
            },
            data.historyDiagnostic
        )
    }
}
