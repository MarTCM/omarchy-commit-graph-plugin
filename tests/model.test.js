// Run with: node --test tests/
const test = require("node:test")
const assert = require("node:assert/strict")
const { execFileSync } = require("node:child_process")
const path = require("node:path")
const Model = require("../Model.js")

const NOW = Date.UTC(2026, 11, 29, 12)
const LEVELS = ["NONE", "FIRST_QUARTILE", "SECOND_QUARTILE", "THIRD_QUARTILE", "FOURTH_QUARTILE"]

function response(days, login = "octocat", breakdown = null, viewerId = "MDQ6VXNlcjE=") {
  const collection = {
    ...(breakdown || {}),
    contributionCalendar: {
      weeks: [{ contributionDays: days.map(([date, count, level]) => ({
        date, contributionCount: count, contributionLevel: LEVELS[level ?? (count ? 1 : 0)] ?? level
      })) }]
    }
  }
  return JSON.stringify({ data: { viewer: { id: viewerId, login, contributionsCollection: collection } } })
}

const snapshotOf = (days, breakdown = null) => Model.parseResponse(response(days, "octocat", breakdown), NOW)

test("reads GitHub's answer", () => {
  const snapshot = snapshotOf([["2026-12-28", 193, 4], ["2026-12-29", 48, 3]], {
    totalCommitContributions: 120,
    totalPullRequestContributions: 12,
    totalPullRequestReviewContributions: 5,
    totalIssueContributions: 4,
    totalRepositoryContributions: 0,
    restrictedContributionsCount: 100
  })
  assert.deepEqual(snapshot, {
    login: "octocat", viewerId: "MDQ6VXNlcjE=", total: 241, fetchedAt: NOW,
    days: [{ date: "2026-12-28", count: 193, level: 4 }, { date: "2026-12-29", count: 48, level: 3 }],
    breakdown: { commits: 120, pullRequests: 12, reviews: 5, issues: 4, repositories: 0, restricted: 100 }
  })
})

test("accepts an answer without a breakdown, and rejects a malformed breakdown", () => {
  assert.equal(snapshotOf([["2026-12-29", 1]]).breakdown, null)
  assert.equal(snapshotOf([["2026-12-29", 1]], { totalCommitContributions: -1 }), null)
  assert.equal(snapshotOf([["2026-12-29", 1]], { totalCommitContributions: "<b>9</b>" }), null)
  assert.equal(snapshotOf([["2026-12-29", 1]], { totalCommitContributions: null }), null)
})

test("puts days in order", () => {
  assert.deepEqual(snapshotOf([["2026-12-29", 1], ["2026-12-28", 2]]).days.map(d => d.count), [2, 1])
})

test("refuses answers it can't trust", () => {
  const bad = {
    "empty": "", "not JSON": "<html>", "null": "null", "no viewer": '{"data":{"viewer":null}}',
    "GraphQL error": '{"errors":[{"message":"nope"}]}',
    "no days": response([]),
    "impossible date": response([["2026-02-30", 1]]),
    "date with markup": response([["<img src=x>", 1]]),
    "negative count": response([["2026-12-29", -1]]),
    "text count": response([["2026-12-29", "<b>9</b>"]]),
    "unknown level": response([["2026-12-29", 1, "FIFTH"]]),
    "repeated day": response([["2026-12-29", 1], ["2026-12-29", 2]]),
    "too many days": response(Array.from({ length: 401 }, (_, i) => [Model.keyForDayNumber(20000 + i), 1])),
    "too long": response([["2026-12-29", 1]]) + " ".repeat(400000)
  }
  for (const [name, raw] of Object.entries(bad)) assert.equal(Model.parseResponse(raw, NOW), null, name)
})

test("drops a login that isn't one, since it ends up in a URL and on screen", () => {
  for (const login of ["<img src=x>", "a/../b", "-x", "a b", "", null, "$(id)", "x".repeat(65)])
    assert.equal(Model.parseResponse(response([["2026-12-29", 1]], login), NOW).login, "", String(login))
  assert.equal(Model.parseResponse(response([["2026-12-29", 1]], "some-one_corp"), NOW).login, "some-one_corp")
})

test("the saved graph survives a round trip", () => {
  const snapshot = snapshotOf([["2026-12-28", 193, 4], ["2026-12-29", 48, 3]], {
    totalCommitContributions: 200,
    totalPullRequestContributions: 10,
    totalPullRequestReviewContributions: 0,
    totalIssueContributions: 1,
    totalRepositoryContributions: 0,
    restrictedContributionsCount: 30
  })
  assert.deepEqual(Model.parseCache(Model.serializeCache(snapshot), NOW), snapshot)
  const legacy = snapshotOf([["2026-12-29", 3]])
  assert.deepEqual(Model.parseCache(Model.serializeCache(legacy), NOW), legacy)
})

test("a damaged saved graph is ignored, and one from the future refreshes at once", () => {
  for (const raw of [
    "", "{", "[]", '{"version":2,"days":[]}',
    '{"version":1,"days":[{"date":"x","count":1,"level":1}]}',
    '{"version":1,"days":[{"date":"2026-12-29","count":1,"level":1}],"breakdown":"bad"}',
    '{"version":1,"days":[{"date":"2026-12-29","count":1,"level":1}],"breakdown":{"commits":"<img src=x>"}}'
  ])
    assert.equal(Model.parseCache(raw, NOW), null, raw)
  const later = { ...snapshotOf([["2026-12-29", 1]]), fetchedAt: NOW + 1 }
  assert.equal(Model.parseCache(Model.serializeCache(later), NOW).fetchedAt, 0)
})

test("builds safe GitHub profile and day URLs", () => {
  assert.equal(Model.profileUrl("octocat"), "https://github.com/octocat")
  assert.equal(Model.profileUrl("octocat", "2026-12-29"), "https://github.com/octocat?tab=overview&from=2026-12-29&to=2026-12-29")
  assert.equal(Model.profileUrl("", "2026-12-29"), "")
  assert.equal(Model.profileUrl("<img src=x>", "2026-12-29"), "")
  assert.equal(Model.profileUrl("octocat", "2026-02-30"), "")
  assert.equal(Model.profileUrl("octocat", "2026-12-29&evil=1"), "")
  assert.equal(Model.profileUrl("octocat", "<img src=x>"), "")
})

test("lists only non-zero breakdown categories in display order", () => {
  assert.deepEqual(Model.breakdownEntries(null), [])
  assert.deepEqual(Model.breakdownEntries({
    commits: 122, pullRequests: 7, reviews: 0, issues: 2, repositories: 16, restricted: 800
  }), [
    { key: "breakdown.commits", count: 122 },
    { key: "breakdown.pullRequests", count: 7 },
    { key: "breakdown.issues", count: 2 },
    { key: "breakdown.repositories", count: 16 },
    { key: "breakdown.restricted", count: 800 }
  ])
})

test("flags a streak at risk only when an active streak has nothing today", () => {
  assert.equal(Model.isStreakAtRisk({ current: 5, longest: 10 }, 0), true)
  assert.equal(Model.isStreakAtRisk({ current: 2, longest: 2 }, 0), true)
  assert.equal(Model.isStreakAtRisk({ current: 5, longest: 10 }, 1), false)
  assert.equal(Model.isStreakAtRisk({ current: 1, longest: 5 }, 0), false)
  assert.equal(Model.isStreakAtRisk({ current: 0, longest: 5 }, 0), false)
  assert.equal(Model.isStreakAtRisk(null, 0), false)
})

test("parses public and private per-day repos without double counting", () => {
  const raw = JSON.stringify({
    data: {
      viewer: {
        contributionsCollection: {
          restrictedContributionsCount: 12,
          commitContributionsByRepository: [
            { repository: { nameWithOwner: "octocat/public-app" }, contributions: { totalCount: 5 } }
          ],
          pullRequestContributionsByRepository: [
            { repository: { nameWithOwner: "org/shared-lib" }, contributions: { totalCount: 2 } }
          ],
          pullRequestReviewContributionsByRepository: [
            { repository: { nameWithOwner: "org/shared-lib" }, contributions: { totalCount: 1 } }
          ],
          issueContributionsByRepository: [],
          repositoryContributions: {
            nodes: [{ repository: { nameWithOwner: "octocat/public-app" } }]
          }
        },
        repositories: {
          nodes: [
            { nameWithOwner: "octocat/public-app", defaultBranchRef: { target: { history: { totalCount: 5 } } } },
            { nameWithOwner: "octocat/secret-api", defaultBranchRef: { target: { history: { totalCount: 9 } } } },
            { nameWithOwner: "<img src=x>/bad", defaultBranchRef: { target: { history: { totalCount: 4 } } } }
          ]
        }
      },
      search: {
        nodes: [
          { __typename: "PullRequest", repository: { nameWithOwner: "octocat/secret-api" } },
          { __typename: "Issue", repository: { nameWithOwner: "octocat/secret-notes" } }
        ]
      }
    }
  })

  const details = Model.parseDayDetails(raw, "octocat")
  assert.deepEqual(details, {
    repos: [
      {
        name: "octocat/secret-api", displayName: "secret-api",
        commits: 9, pullRequests: 1, reviews: 0, issues: 0, created: false, total: 10
      },
      {
        name: "octocat/public-app", displayName: "public-app",
        commits: 5, pullRequests: 0, reviews: 0, issues: 0, created: true, total: 6
      },
      {
        name: "org/shared-lib", displayName: "org/shared-lib",
        commits: 0, pullRequests: 2, reviews: 1, issues: 0, created: false, total: 3
      },
      {
        name: "octocat/secret-notes", displayName: "secret-notes",
        commits: 0, pullRequests: 0, reviews: 0, issues: 1, created: false, total: 1
      }
    ],
    otherPrivate: 1
  })
  assert.deepEqual(Model.repoActivityEntries(details.repos[1]), [
    { key: "breakdown.commits", count: 5 },
    { key: "day.created", count: 0 }
  ])
})

test("attributes private repo creation only when owned by viewer and inside the day range", () => {
  const raw = JSON.stringify({
    data: {
      viewer: {
        contributionsCollection: {
          restrictedContributionsCount: 5,
          commitContributionsByRepository: [],
          pullRequestContributionsByRepository: [],
          pullRequestReviewContributionsByRepository: [],
          issueContributionsByRepository: [],
          repositoryContributions: { nodes: [] }
        },
        repositories: {
          nodes: [
            {
              nameWithOwner: "octocat/new-private",
              createdAt: "2026-12-29T10:30:00Z",
              defaultBranchRef: { target: { history: { totalCount: 2 } } }
            },
            {
              nameWithOwner: "octocat/empty-private",
              createdAt: "2026-12-29T15:00:00Z",
              defaultBranchRef: null
            },
            {
              nameWithOwner: "octocat/old-private",
              createdAt: "2026-12-28T10:00:00Z",
              defaultBranchRef: null
            },
            {
              nameWithOwner: "acme/team-private",
              createdAt: "2026-12-29T11:00:00Z",
              defaultBranchRef: null
            }
          ]
        }
      },
      search: { nodes: [] }
    }
  })

  const range = { from: "2026-12-29T00:00:00+00:00", to: "2026-12-29T23:59:59+00:00" }
  const withRange = Model.parseDayDetails(raw, "octocat", range)
  assert.deepEqual(withRange, {
    repos: [
      {
        name: "octocat/new-private", displayName: "new-private",
        commits: 2, pullRequests: 0, reviews: 0, issues: 0, created: true, total: 3
      },
      {
        name: "octocat/empty-private", displayName: "empty-private",
        commits: 0, pullRequests: 0, reviews: 0, issues: 0, created: true, total: 1
      }
    ],
    otherPrivate: 1
  })

  // Without a range, existing callers still work and skip createdAt matching.
  const withoutRange = Model.parseDayDetails(raw, "octocat")
  assert.deepEqual(withoutRange, {
    repos: [
      {
        name: "octocat/new-private", displayName: "new-private",
        commits: 2, pullRequests: 0, reviews: 0, issues: 0, created: false, total: 2
      }
    ],
    otherPrivate: 3
  })
})

test("rejects malformed day details and invalid day ranges", () => {
  assert.equal(Model.parseDayDetails("", "octocat"), null)
  assert.equal(Model.parseDayDetails('{"data":{"viewer":{"contributionsCollection":{"restrictedContributionsCount":"<b>1</b>"}}}}', "octocat"), null)
  assert.equal(Model.dayRange("not-a-date"), null)
  assert.equal(Model.dayRange("2026-02-30"), null)
  const range = Model.dayRange("2026-12-29")
  assert.ok(range.from.startsWith("2026-12-29T00:00:00"))
  assert.ok(range.to.startsWith("2026-12-29T23:59:59"))
  // Partial GraphQL response where search errored still keeps viewer repo data.
  const partial = Model.parseDayDetails(JSON.stringify({
    data: {
      viewer: {
        contributionsCollection: {
          restrictedContributionsCount: 0,
          commitContributionsByRepository: [
            { repository: { nameWithOwner: "octocat/demo" }, contributions: { totalCount: 3 } }
          ]
        }
      },
      search: null
    },
    errors: [{ message: "search rate limit" }]
  }), "octocat")
  assert.deepEqual(partial, {
    repos: [{
      name: "octocat/demo", displayName: "demo",
      commits: 3, pullRequests: 0, reviews: 0, issues: 0, created: false, total: 3
    }],
    otherPrivate: 0
  })
})

test("recent days end today, with gaps filled in", () => {
  const snapshot = snapshotOf([["2026-12-27", 5], ["2026-12-29", 7], ["2026-12-30", 9]])
  assert.deepEqual(Model.recentDays(snapshot, 4, "2026-12-29").map(d => [d.date, d.count]),
    [["2026-12-26", 0], ["2026-12-27", 5], ["2026-12-28", 0], ["2026-12-29", 7]])
  assert.equal(Model.recentDays(null, 14, "2026-12-29").length, 14)
  assert.deepEqual(Model.recentDays(snapshot, 14, "nonsense"), [])
})

test("recent days cross months, years and leap days", () => {
  assert.deepEqual(Model.recentDays(null, 3, "2027-01-01").map(d => d.date), ["2026-12-30", "2026-12-31", "2027-01-01"])
  assert.deepEqual(Model.recentDays(null, 3, "2028-03-01").map(d => d.date), ["2028-02-28", "2028-02-29", "2028-03-01"])
})

test("the year grid lines days up by weekday", () => {
  const start = Model.dayNumber("2025-12-30")
  const days = Array.from({ length: 365 }, (_, i) => [Model.keyForDayNumber(start + i), i])
  const grid = Model.yearGrid(snapshotOf(days), 53, "2026-12-29")
  assert.equal(grid.length, 53)
  grid.forEach(column => column.forEach((day, row) => {
    if (day) assert.equal(new Date(day.date + "T00:00:00Z").getUTCDay(), row, day.date)
  }))
  assert.equal(grid.flat().filter(Boolean).length, 365)
  assert.equal(grid[52][2].date, "2026-12-29")
  assert.equal(grid[52][3], null)
  assert.equal(grid[0][1], null)
})

test("the grid always reaches today, on every weekday", () => {
  const start = Model.dayNumber("2027-01-01")
  // Steps of 11 land on every weekday and run through two years, a leap day included.
  for (let i = 0; i < 803; i += 11) {
    const today = start + i
    const days = Array.from({ length: 365 }, (_, d) => [Model.keyForDayNumber(today - 364 + d), 1])
    const shown = Model.yearGrid(snapshotOf(days), 53, Model.keyForDayNumber(today)).flat().filter(Boolean)
    assert.equal(shown.length, 365)
    assert.equal(shown.at(-1).date, Model.keyForDayNumber(today))
  }
})

test("month names never touch or run off the end", () => {
  const start = Model.dayNumber("2026-01-01")
  for (let i = 0; i < 400; i += 3) {
    const columns = Model.yearGrid(null, 53, Model.keyForDayNumber(start + i))
    const labels = Model.monthLabels(columns, 3)
    assert.ok(labels.length >= 11 && labels.length <= 13, `${labels.length} labels`)
    labels.forEach((label, n) => {
      if (n) assert.ok(label.column - labels[n - 1].column >= 3)
      assert.ok(label.column <= 51)
    })
  }
})

test("streaks", () => {
  const streaks = (days, today) => Model.streaks(snapshotOf(days), today)
  const days = [["2026-12-20", 1], ["2026-12-21", 1], ["2026-12-22", 1], ["2026-12-23", 0], ["2026-12-27", 1], ["2026-12-28", 2]]
  assert.deepEqual(streaks([...days, ["2026-12-29", 4]], "2026-12-29"), { current: 3, longest: 3 })
  assert.deepEqual(streaks([...days, ["2026-12-29", 0]], "2026-12-29"), { current: 2, longest: 3 }, "today isn't over yet")
  assert.deepEqual(streaks(days, "2026-12-30"), { current: 0, longest: 3 }, "a full day was missed")
  assert.deepEqual(streaks([["2026-12-25", 1], ["2026-12-27", 1]], "2026-12-27"), { current: 1, longest: 1 }, "a missing day breaks it")
  assert.deepEqual(Model.streaks(null, "2026-12-29"), { current: 0, longest: 0 })
})

test("failures are told apart by what fixes them", () => {
  assert.equal(Model.failureReason(127, ""), "missing")
  assert.equal(Model.failureReason(4, ""), "auth")
  assert.equal(Model.failureReason(1, "gh: Bad credentials (HTTP 401)"), "auth")
  assert.equal(Model.failureReason(1, "error connecting to api.github.com"), "network")
  assert.equal(Model.failureReason(124, ""), "network")
  assert.equal(Model.failureReason(0, ""), "network")
})

test("retries back off, up to the normal wait", () => {
  const minutes = [1, 2, 3, 4, 5, 6, 50].map(n => Model.retryDelay(n, 30 * 60000) / 60000)
  assert.deepEqual(minutes, [1, 2, 4, 8, 16, 30, 30])
})

test("a refresh is due when it's never run, the wait is up, or the clock went back", () => {
  assert.equal(Model.isDue(0, NOW, 1000), true)
  assert.equal(Model.isDue(NOW - 999, NOW, 1000), false)
  assert.equal(Model.isDue(NOW - 1000, NOW, 1000), true)
  assert.equal(Model.isDue(NOW + 5000, NOW, 1000), true)
})

test("settings are kept in range", () => {
  const days = (value) => Model.boundedInteger(value, 14, 3, 30)
  assert.deepEqual([7, "7", 0, 999, "abc", null, "", undefined, NaN].map(days), [7, 7, 3, 30, 14, 14, 14, 14, 14])
})

test("asks for 365 local days, whatever the time zone", () => {
  const script = `
    const Model = require(${JSON.stringify(path.join(__dirname, "../Model.js"))})
    const at = new Date(2026, 6, 1, 0, 30)
    console.log(JSON.stringify(Model.queryRange(at)))`
  const range = (TZ) => JSON.parse(execFileSync(process.execPath, ["-e", script], { env: { ...process.env, TZ } }))
  assert.deepEqual(range("UTC"), { from: "2025-07-02T00:00:00+00:00", to: "2026-07-01T23:59:59+00:00" })
  assert.deepEqual(range("Asia/Tokyo"), { from: "2025-07-02T00:00:00+09:00", to: "2026-07-01T23:59:59+09:00" })
  assert.deepEqual(range("America/New_York"), { from: "2025-07-02T00:00:00-04:00", to: "2026-07-01T23:59:59-04:00" })
  assert.deepEqual(range("Asia/Kolkata"), { from: "2025-07-02T00:00:00+05:30", to: "2026-07-01T23:59:59+05:30" })
})
