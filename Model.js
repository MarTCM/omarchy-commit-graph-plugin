// Everything that can be worked out without QML: reading GitHub's answer,
// picking the days to draw, streaks, and when to try again. Days are handled
// as "YYYY-MM-DD" keys and whole day numbers, so no time zone or daylight
// saving change can shift one.

var DAY_MS = 86400000
var MINUTE_MS = 60000
var YEAR_DAYS = 365
// Far above a real answer (about 35 kB) and far below anything that would
// make the shell stutter while parsing.
var MAX_RESPONSE_LENGTH = 400000
var MAX_DAYS = 400
var MAX_COUNT = 1000000

var LEVELS = {
  NONE: 0,
  FIRST_QUARTILE: 1,
  SECOND_QUARTILE: 2,
  THIRD_QUARTILE: 3,
  FOURTH_QUARTILE: 4
}

function pad(value) {
  return value < 10 ? "0" + value : String(value)
}

function dateKey(date) {
  return date.getFullYear() + "-" + pad(date.getMonth() + 1) + "-" + pad(date.getDate())
}

// Whole days since 1970-01-01, or NaN for anything that is not a real date.
function dayNumber(key) {
  var match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(key))
  if (!match) return NaN
  var ms = Date.UTC(Number(match[1]), Number(match[2]) - 1, Number(match[3]))
  return keyForDayNumber(ms / DAY_MS) === match[0] ? ms / DAY_MS : NaN
}

function keyForDayNumber(number) {
  return new Date(number * DAY_MS).toISOString().slice(0, 10)
}

// 0 is Sunday, where GitHub starts its weeks too.
function weekday(number) {
  return (((number + 4) % 7) + 7) % 7
}

// Noon, so the date survives any daylight saving change.
function localDate(key) {
  var parts = String(key).split("-")
  return new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]), 12)
}

function withOffset(date) {
  var offset = -date.getTimezoneOffset()
  var size = Math.abs(offset)
  return dateKey(date) + "T" + pad(date.getHours()) + ":" + pad(date.getMinutes()) + ":" + pad(date.getSeconds())
    + (offset < 0 ? "-" : "+") + pad(Math.floor(size / 60)) + ":" + pad(size % 60)
}

// The year ending tonight, on this machine's clock. Asked for no range, GitHub
// stops at the current day in UTC, which leaves today out for hours in places
// ahead of it.
function queryRange(now) {
  var year = now.getFullYear()
  var month = now.getMonth()
  var day = now.getDate()
  return {
    from: withOffset(new Date(year, month, day - (YEAR_DAYS - 1), 0, 0, 0)),
    to: withOffset(new Date(year, month, day, 23, 59, 59))
  }
}

function dayRange(key) {
  if (isNaN(dayNumber(key))) return null
  var parts = String(key).split("-")
  var year = Number(parts[0])
  var month = Number(parts[1]) - 1
  var day = Number(parts[2])
  return {
    from: withOffset(new Date(year, month, day, 0, 0, 0)),
    to: withOffset(new Date(year, month, day, 23, 59, 59))
  }
}

function cleanLogin(value) {
  var login = String(value || "")
  return /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/.test(login) ? login : ""
}

function cleanViewerId(value) {
  var id = String(value || "")
  return /^[A-Za-z0-9_=+-]{1,128}$/.test(id) ? id : ""
}

function cleanRepoName(value) {
  var name = String(value || "")
  return /^[A-Za-z0-9_.-]{1,100}\/[A-Za-z0-9_.-]{1,100}$/.test(name) ? name : ""
}

function shortRepoName(nameWithOwner, login) {
  var safeName = cleanRepoName(nameWithOwner)
  if (!safeName) return ""
  var safeLogin = cleanLogin(login)
  if (safeLogin && safeName.slice(0, safeLogin.length + 1).toLowerCase() === (safeLogin + "/").toLowerCase())
    return safeName.slice(safeLogin.length + 1)
  return safeName
}

function profileUrl(login, dateKey) {
  var safeLogin = cleanLogin(login)
  if (!safeLogin) return ""
  var base = "https://github.com/" + safeLogin
  if (dateKey === undefined || dateKey === null || dateKey === "") return base
  if (isNaN(dayNumber(dateKey))) return ""
  var safeDate = String(dateKey)
  return base + "?tab=overview&from=" + safeDate + "&to=" + safeDate
}

function cleanNonNegativeInt(value) {
  if (value === null || value === "" || typeof value === "boolean") return NaN
  var number = Math.floor(Number(value))
  if (!isFinite(number) || number < 0) return NaN
  return Math.min(number, MAX_COUNT)
}

var BREAKDOWN_KEYS = [
  ["commits", "totalCommitContributions", "breakdown.commits"],
  ["pullRequests", "totalPullRequestContributions", "breakdown.pullRequests"],
  ["reviews", "totalPullRequestReviewContributions", "breakdown.reviews"],
  ["issues", "totalIssueContributions", "breakdown.issues"],
  ["repositories", "totalRepositoryContributions", "breakdown.repositories"],
  ["restricted", "restrictedContributionsCount", "breakdown.restricted"]
]

// Returns null when no breakdown fields are present (e.g. an older cache),
// undefined when any field is invalid, or a sanitized breakdown object.
function cleanBreakdown(source, useGraphqlKeys) {
  if (source === undefined || source === null) return null
  if (typeof source !== "object" || Array.isArray(source)) return undefined
  var present = false
  var result = {}
  for (var i = 0; i < BREAKDOWN_KEYS.length; i++) {
    var outKey = BREAKDOWN_KEYS[i][0]
    var inKey = useGraphqlKeys ? BREAKDOWN_KEYS[i][1] : outKey
    if (source[inKey] === undefined) {
      result[outKey] = 0
      continue
    }
    present = true
    var count = cleanNonNegativeInt(source[inKey])
    if (isNaN(count)) return undefined
    result[outKey] = count
  }
  return present ? result : null
}

function cleanDay(date, count, level) {
  if (isNaN(dayNumber(date))) return null
  var number = cleanNonNegativeInt(count)
  if (isNaN(number)) return null
  var step = Math.floor(Number(level))
  if (!isFinite(step)) return null
  return {
    date: String(date),
    count: number,
    level: Math.max(0, Math.min(4, step))
  }
}

// One entry a day in order, whatever order they came in. Null when there is
// nothing usable, so a broken answer never replaces a good graph.
function buildSnapshot(login, days, fetchedAt, breakdown, viewerId) {
  if (days.length === 0 || days.length > MAX_DAYS) return null
  var sorted = days.slice().sort(function(a, b) { return a.date < b.date ? -1 : a.date > b.date ? 1 : 0 })
  var unique = []
  var total = 0
  for (var i = 0; i < sorted.length; i++) {
    if (unique.length > 0 && unique[unique.length - 1].date === sorted[i].date) return null
    unique.push(sorted[i])
    total += sorted[i].count
  }
  return {
    login: cleanLogin(login),
    viewerId: cleanViewerId(viewerId),
    days: unique,
    total: total,
    fetchedAt: fetchedAt,
    breakdown: breakdown || null
  }
}

function parseJson(raw) {
  var text = String(raw || "")
  if (text.length === 0 || text.length > MAX_RESPONSE_LENGTH) return null
  try {
    var parsed = JSON.parse(text)
    return parsed && typeof parsed === "object" ? parsed : null
  } catch (e) {
    return null
  }
}

function parseResponse(raw, nowMs) {
  var parsed = parseJson(raw)
  var viewer = parsed && parsed.data ? parsed.data.viewer : null
  var collection = viewer ? viewer.contributionsCollection : null
  var calendar = collection ? collection.contributionCalendar : null
  if (!calendar || !Array.isArray(calendar.weeks)) return null

  var breakdown = cleanBreakdown(collection, true)
  if (breakdown === undefined) return null

  var days = []
  for (var w = 0; w < calendar.weeks.length; w++) {
    var week = calendar.weeks[w] ? calendar.weeks[w].contributionDays : null
    if (!Array.isArray(week)) return null
    for (var d = 0; d < week.length; d++) {
      var entry = week[d] || {}
      var day = cleanDay(entry.date, entry.contributionCount, LEVELS[entry.contributionLevel])
      if (!day || days.length >= MAX_DAYS) return null
      days.push(day)
    }
  }
  return buildSnapshot(viewer.login, days, nowMs, breakdown, viewer.id)
}

// The saved graph is a file anyone could have edited, so it is checked like
// GitHub's answer is.
function parseCache(raw, nowMs) {
  var parsed = parseJson(raw)
  if (!parsed || parsed.version !== 1 || !Array.isArray(parsed.days)) return null
  if (parsed.days.length > MAX_DAYS) return null
  var breakdown = cleanBreakdown(parsed.breakdown, false)
  if (breakdown === undefined) return null
  var days = []
  for (var i = 0; i < parsed.days.length; i++) {
    var entry = parsed.days[i] || {}
    var day = cleanDay(entry.date, entry.count, entry.level)
    if (!day) return null
    days.push(day)
  }
  var fetchedAt = Number(parsed.fetchedAt)
  // A time in the future would hold off every refresh until it came round.
  if (!isFinite(fetchedAt) || fetchedAt < 0 || fetchedAt > nowMs) fetchedAt = 0
  return buildSnapshot(parsed.login, days, fetchedAt, breakdown, parsed.viewerId)
}

function serializeCache(snapshot) {
  var payload = {
    version: 1,
    login: snapshot.login,
    fetchedAt: snapshot.fetchedAt,
    days: snapshot.days
  }
  if (snapshot.viewerId) payload.viewerId = snapshot.viewerId
  if (snapshot.breakdown) payload.breakdown = snapshot.breakdown
  return JSON.stringify(payload) + "\n"
}

function parseDayDetails(raw, login, range) {
  var parsed = parseJson(raw)
  var viewer = parsed && parsed.data ? parsed.data.viewer : null
  var collection = viewer ? viewer.contributionsCollection : null
  if (!collection || typeof collection !== "object") return null

  var restricted = collection.restrictedContributionsCount === undefined
    ? 0 : cleanNonNegativeInt(collection.restrictedContributionsCount)
  if (isNaN(restricted)) return null

  var safeLogin = cleanLogin(login)
  var byRepo = {}

  function ensureRepo(rawName) {
    var safeName = cleanRepoName(rawName)
    if (!safeName) return null
    var key = safeName.toLowerCase()
    if (!byRepo[key]) {
      byRepo[key] = {
        name: safeName,
        displayName: shortRepoName(safeName, safeLogin),
        commits: 0,
        pullRequests: 0,
        reviews: 0,
        issues: 0,
        created: false,
        _pubCommits: false,
        _pubPRs: false,
        _pubIssues: false
      }
    }
    return byRepo[key]
  }

  function addRepoGroups(groups, field, flag) {
    if (!Array.isArray(groups)) return
    var limit = Math.min(groups.length, 30)
    for (var i = 0; i < limit; i++) {
      var group = groups[i]
      if (!group || !group.repository || !group.contributions) continue
      var count = cleanNonNegativeInt(group.contributions.totalCount)
      if (isNaN(count) || count <= 0) continue
      var repo = ensureRepo(group.repository.nameWithOwner)
      if (!repo) continue
      repo[field] += count
      if (flag) repo[flag] = true
    }
  }

  addRepoGroups(collection.commitContributionsByRepository, "commits", "_pubCommits")
  addRepoGroups(collection.pullRequestContributionsByRepository, "pullRequests", "_pubPRs")
  addRepoGroups(collection.pullRequestReviewContributionsByRepository, "reviews", "")
  addRepoGroups(collection.issueContributionsByRepository, "issues", "_pubIssues")

  var createdNodes = collection.repositoryContributions && Array.isArray(collection.repositoryContributions.nodes)
    ? collection.repositoryContributions.nodes : []
  for (var c = 0; c < Math.min(createdNodes.length, 30); c++) {
    var createdRepo = createdNodes[c] && createdNodes[c].repository
      ? ensureRepo(createdNodes[c].repository.nameWithOwner) : null
    if (createdRepo) createdRepo.created = true
  }

  var fromMs = range && typeof range.from === "string" ? Date.parse(range.from) : NaN
  var toMs = range && typeof range.to === "string" ? Date.parse(range.to) : NaN
  var ownerPrefix = safeLogin !== "" ? (safeLogin + "/").toLowerCase() : ""

  var matchedPrivate = 0
  if (restricted > 0) {
    var privNodes = viewer.repositories && Array.isArray(viewer.repositories.nodes)
      ? viewer.repositories.nodes : []
    for (var p = 0; p < Math.min(privNodes.length, 50); p++) {
      var node = privNodes[p]
      if (!node) continue
      var safeNodeName = cleanRepoName(node.nameWithOwner)
      if (!safeNodeName) continue

      var history = node.defaultBranchRef && node.defaultBranchRef.target
        ? node.defaultBranchRef.target.history : null
      var privCount = history ? cleanNonNegativeInt(history.totalCount) : 0
      if (!isNaN(privCount) && privCount > 0) {
        var privRepo = ensureRepo(safeNodeName)
        if (privRepo && !privRepo._pubCommits) {
          privRepo.commits += privCount
          matchedPrivate += privCount
        }
      }

      var createdMs = typeof node.createdAt === "string" ? Date.parse(node.createdAt) : NaN
      if (ownerPrefix !== "" && safeNodeName.slice(0, ownerPrefix.length).toLowerCase() === ownerPrefix
          && isFinite(fromMs) && isFinite(toMs) && fromMs <= toMs && isFinite(createdMs)
          && createdMs >= fromMs && createdMs < toMs + 1000) {
        var createdPrivRepo = ensureRepo(safeNodeName)
        if (createdPrivRepo && !createdPrivRepo.created) {
          createdPrivRepo.created = true
          matchedPrivate += 1
        }
      }
    }

    var searchNodes = parsed.data && parsed.data.search && Array.isArray(parsed.data.search.nodes)
      ? parsed.data.search.nodes : []
    for (var s = 0; s < Math.min(searchNodes.length, 30); s++) {
      var item = searchNodes[s]
      if (!item || !item.repository) continue
      var searchRepo = ensureRepo(item.repository.nameWithOwner)
      if (!searchRepo) continue
      if (item.__typename === "PullRequest" && !searchRepo._pubPRs) {
        searchRepo.pullRequests += 1
        matchedPrivate += 1
      } else if (item.__typename === "Issue" && !searchRepo._pubIssues) {
        searchRepo.issues += 1
        matchedPrivate += 1
      }
    }
  }

  var repos = []
  for (var key in byRepo) {
    var r = byRepo[key]
    var total = r.commits + r.pullRequests + r.reviews + r.issues + (r.created ? 1 : 0)
    if (total <= 0) continue
    repos.push({
      name: r.name,
      displayName: r.displayName,
      commits: r.commits,
      pullRequests: r.pullRequests,
      reviews: r.reviews,
      issues: r.issues,
      created: r.created,
      total: total
    })
  }
  repos.sort(function(a, b) {
    if (b.total !== a.total) return b.total - a.total
    return a.displayName < b.displayName ? -1 : a.displayName > b.displayName ? 1 : 0
  })

  return {
    repos: repos,
    otherPrivate: Math.max(0, restricted - matchedPrivate)
  }
}

function repoActivityEntries(repo) {
  if (!repo) return []
  var entries = []
  if (repo.commits > 0) entries.push({ key: "breakdown.commits", count: repo.commits })
  if (repo.pullRequests > 0) entries.push({ key: "breakdown.pullRequests", count: repo.pullRequests })
  if (repo.reviews > 0) entries.push({ key: "breakdown.reviews", count: repo.reviews })
  if (repo.issues > 0) entries.push({ key: "breakdown.issues", count: repo.issues })
  if (repo.created) entries.push({ key: "day.created", count: 0 })
  return entries
}

function daysByNumber(snapshot) {
  var map = {}
  var days = snapshot ? snapshot.days : []
  for (var i = 0; i < days.length; i++) map[dayNumber(days[i].date)] = days[i]
  return map
}

function emptyDay(number) {
  return { date: keyForDayNumber(number), count: 0, level: 0 }
}

// The last `count` days ending today, oldest first. Days the snapshot does not
// reach, like this morning before the first refresh, are empty.
function recentDays(snapshot, count, todayKey) {
  var today = dayNumber(todayKey)
  if (isNaN(today)) return []
  var map = daysByNumber(snapshot)
  var result = []
  for (var n = today - count + 1; n <= today; n++) result.push(map[n] || emptyDay(n))
  return result
}

// Columns of seven, Sunday first, ending with the week today is in. Slots
// before the snapshot starts or after today are null and stay blank.
function yearGrid(snapshot, weeks, todayKey) {
  var today = dayNumber(todayKey)
  if (isNaN(today)) return []
  var map = daysByNumber(snapshot)
  var first = snapshot && snapshot.days.length > 0 ? dayNumber(snapshot.days[0].date) : today - YEAR_DAYS + 1
  var sunday = today - weekday(today) - (weeks - 1) * 7
  var columns = []
  for (var c = 0; c < weeks; c++) {
    var column = []
    for (var r = 0; r < 7; r++) {
      var n = sunday + c * 7 + r
      column.push(n < first || n > today ? null : (map[n] || emptyDay(n)))
    }
    columns.push(column)
  }
  return columns
}

// Where each month's name goes: over the first column that holds its 1st,
// skipping one that would run into the name before it or off the end.
function monthLabels(columns, minimumGap) {
  var labels = []
  for (var c = 0; c < columns.length; c++) {
    for (var r = 0; r < 7; r++) {
      var day = columns[c][r]
      if (!day || day.date.slice(8) !== "01") continue
      var previous = labels.length > 0 ? labels[labels.length - 1].column : -minimumGap
      if (c - previous >= minimumGap && columns.length - c >= minimumGap - 1)
        labels.push({ column: c, month: Number(day.date.slice(5, 7)) - 1 })
    }
  }
  return labels
}

// A streak is still alive on a day with nothing in it yet, so the current one
// may end yesterday.
function streaks(snapshot, todayKey) {
  var today = dayNumber(todayKey)
  var days = snapshot ? snapshot.days : []
  var longest = 0
  var run = 0
  var previous = NaN
  var runEnds = NaN
  for (var i = 0; i < days.length; i++) {
    var n = dayNumber(days[i].date)
    if (n > today) break
    if (days[i].count > 0) {
      run = n === previous + 1 ? run + 1 : 1
      previous = n
      runEnds = n
      longest = Math.max(longest, run)
    }
  }
  return { current: runEnds >= today - 1 ? run : 0, longest: longest }
}

function bestCount(snapshot) {
  var best = 0
  var days = snapshot ? snapshot.days : []
  for (var i = 0; i < days.length; i++) best = Math.max(best, days[i].count)
  return best
}

function isStreakAtRisk(streaksInfo, todayCount) {
  return !!(streaksInfo && streaksInfo.current >= 2 && todayCount === 0)
}

function breakdownEntries(breakdown) {
  if (!breakdown) return []
  var entries = []
  for (var i = 0; i < BREAKDOWN_KEYS.length; i++) {
    var count = breakdown[BREAKDOWN_KEYS[i][0]]
    if (count > 0) entries.push({ key: BREAKDOWN_KEYS[i][2], count: count })
  }
  return entries
}

// What went wrong, in terms of what the user can do about it: "missing" (no
// GitHub CLI), "auth" (not signed in, or the sign-in no longer works) or
// "network" (anything that may pass by itself).
function failureReason(exitCode, stderr) {
  if (exitCode === 127) return "missing"
  if (exitCode === 4 || /HTTP 401|gh auth login/.test(String(stderr || ""))) return "auth"
  return "network"
}

// 1, 2, 4, 8... minutes, never longer than the normal wait between refreshes.
function retryDelay(failures, intervalMs) {
  return Math.min(intervalMs, MINUTE_MS * Math.pow(2, Math.max(0, Math.min(failures, 12) - 1)))
}

function isDue(lastAttemptMs, nowMs, waitMs) {
  var elapsed = nowMs - lastAttemptMs
  return lastAttemptMs <= 0 || elapsed < 0 || elapsed >= waitMs
}

function boundedInteger(value, fallback, minimum, maximum) {
  var number = Math.round(Number(value))
  if (value === null || value === "" || !isFinite(number)) number = fallback
  return Math.max(minimum, Math.min(maximum, number))
}

if (typeof module !== "undefined") {
  module.exports = {
    dateKey: dateKey, dayNumber: dayNumber, keyForDayNumber: keyForDayNumber, weekday: weekday,
    localDate: localDate, queryRange: queryRange, dayRange: dayRange, profileUrl: profileUrl,
    shortRepoName: shortRepoName, parseResponse: parseResponse, parseCache: parseCache,
    serializeCache: serializeCache, parseDayDetails: parseDayDetails, repoActivityEntries: repoActivityEntries,
    recentDays: recentDays, yearGrid: yearGrid, monthLabels: monthLabels, streaks: streaks,
    bestCount: bestCount, isStreakAtRisk: isStreakAtRisk, breakdownEntries: breakdownEntries,
    failureReason: failureReason, retryDelay: retryDelay, isDue: isDue, boundedInteger: boundedInteger
  }
}
