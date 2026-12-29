import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import qs.Commons
import "Model.js" as Model

// Fetches the contribution calendar through the GitHub CLI and keeps the last
// good one on disk. The shell runs one of these for every monitor's widget to
// share. The CLI signs the request itself, so no token ever passes through
// here.
Item {
  id: root

  property var shell: null
  property int refreshMinutes: 30

  // { login, days: [{ date, count, level }], total, fetchedAt }, or null
  // before the first answer.
  property var snapshot: null
  // "", "missing", "auth" or "network"; see Model.failureReason.
  property string error: ""
  readonly property bool loading: fetchProc.running
  property string todayKey: Model.dateKey(new Date())

  // In-memory cache of per-day repository activity, populated lazily when the
  // user inspects a day in the card. Never written to disk.
  property var dayDetailsCache: ({})
  property var dayCacheOrder: []
  property string loadingDayKey: ""
  property string pendingDayKey: ""
  property string dayErrorKey: ""
  property bool dayCancelled: false

  property bool cacheRead: false
  property int failures: 0
  property double lastAttemptMs: 0

  readonly property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache") + "/martcm.commit-graph"
  readonly property int intervalMs: Math.max(5, refreshMinutes) * 60000
  readonly property bool online: Networking.connectivity === NetworkConnectivity.Full

  readonly property string query: "query($from: DateTime!, $to: DateTime!) { viewer { id login"
    + " contributionsCollection(from: $from, to: $to) {"
    + " totalCommitContributions totalPullRequestContributions"
    + " totalPullRequestReviewContributions totalIssueContributions"
    + " totalRepositoryContributions restrictedContributionsCount"
    + " contributionCalendar { weeks {"
    + " contributionDays { date contributionCount contributionLevel } } } } } }"

  readonly property string dayCollectionFields: "contributionsCollection(from: $from, to: $to) {"
    + " restrictedContributionsCount"
    + " commitContributionsByRepository(maxRepositories: 10) { repository { nameWithOwner } contributions { totalCount } }"
    + " pullRequestContributionsByRepository(maxRepositories: 10) { repository { nameWithOwner } contributions { totalCount } }"
    + " pullRequestReviewContributionsByRepository(maxRepositories: 10) { repository { nameWithOwner } contributions { totalCount } }"
    + " issueContributionsByRepository(maxRepositories: 10) { repository { nameWithOwner } contributions { totalCount } }"
    + " repositoryContributions(first: 10) { nodes { repository { nameWithOwner } } } }"

  readonly property string basicDayQuery: "query($from: DateTime!, $to: DateTime!) { viewer { "
    + dayCollectionFields + " } }"

  readonly property string fullDayQuery: "query($from: DateTime!, $to: DateTime!, $since: GitTimestamp!, $until: GitTimestamp!, $vid: ID!, $sq: String!) {"
    + " viewer { " + dayCollectionFields
    + " repositories(first: 50, privacy: PRIVATE, orderBy: {field: PUSHED_AT, direction: DESC}, affiliations: [OWNER, COLLABORATOR, ORGANIZATION_MEMBER]) {"
    + " nodes { nameWithOwner createdAt defaultBranchRef { target { ... on Commit { history(since: $since, until: $until, author: { id: $vid }) { totalCount } } } } } } }"
    + " search(query: $sq, type: ISSUE, first: 20) { nodes { __typename"
    + " ... on PullRequest { repository { nameWithOwner } }"
    + " ... on Issue { repository { nameWithOwner } } } } }"

  function refresh() {
    if (!cacheRead || fetchProc.running) return
    var range = Model.queryRange(new Date())
    lastAttemptMs = Date.now()
    fetchProc.command = ["timeout", "--kill-after=5", "30", "gh", "api", "graphql", "--hostname", "github.com",
      "-f", "query=" + query, "-f", "from=" + range.from, "-f", "to=" + range.to]
    fetchProc.running = true
  }

  function storeDayDetails(dateKey, details) {
    var next = {}
    for (var k in dayDetailsCache) next[k] = dayDetailsCache[k]
    var order = dayCacheOrder.filter(function(item) { return item !== dateKey })
    order.push(dateKey)
    while (order.length > 64) delete next[order.shift()]
    next[dateKey] = details
    dayCacheOrder = order
    dayDetailsCache = next
  }

  function clearDayDetails() {
    dayDetailsCache = ({})
    dayCacheOrder = []
    dayErrorKey = ""
  }

  function startPendingDayFetch() {
    var key = pendingDayKey
    pendingDayKey = ""
    if (key === "" || !snapshot || dayDetailsCache[key]) return
    var range = Model.dayRange(key)
    if (!range) return
    loadingDayKey = key
    dayCancelled = false
    if (dayErrorKey === key) dayErrorKey = ""
    var cmd = ["timeout", "--kill-after=5", "15", "gh", "api", "graphql", "--hostname", "github.com"]
    if (snapshot.viewerId && snapshot.login) {
      var sq = "author:" + snapshot.login + " is:private created:" + range.from + ".." + range.to
      cmd.push("-f", "query=" + fullDayQuery, "-f", "from=" + range.from, "-f", "to=" + range.to,
        "-f", "since=" + range.from, "-f", "until=" + range.to, "-f", "vid=" + snapshot.viewerId, "-f", "sq=" + sq)
    } else {
      cmd.push("-f", "query=" + basicDayQuery, "-f", "from=" + range.from, "-f", "to=" + range.to)
    }
    dayProc.command = cmd
    dayProc.running = true
  }

  function fetchDayDetails(dateKey) {
    if (!dateKey || !snapshot || dayDetailsCache[dateKey]) return
    if (loadingDayKey === dateKey) return
    pendingDayKey = dateKey
    if (dayProc.running) {
      dayCancelled = true
      dayProc.running = false
      return
    }
    startPendingDayFetch()
  }

  function cancelDayFetch() {
    pendingDayKey = ""
    if (dayProc.running) {
      dayCancelled = true
      dayProc.running = false
    }
  }

  // Once a minute, which covers the interval, a retry, midnight, and waking
  // from sleep, where a timer set for the full wait would come late.
  function tick() {
    var key = Model.dateKey(new Date())
    var newDay = key !== todayKey
    if (newDay) todayKey = key
    var wait = failures > 0 ? Model.retryDelay(failures, intervalMs) : intervalMs
    if (newDay || Model.isDue(lastAttemptMs, Date.now(), wait)) refresh()
  }

  function finishCacheRead(raw) {
    if (cacheRead) return
    var saved = Model.parseCache(raw, Date.now())
    if (saved) {
      snapshot = saved
      lastAttemptMs = saved.fetchedAt
    }
    cacheRead = true
    tick()
  }

  onOnlineChanged: if (online && error !== "") refresh()

  Timer {
    interval: 60000
    running: true
    repeat: true
    onTriggered: root.tick()
  }

  Process {
    id: fetchProc
    environment: ({ GH_PROMPT_DISABLED: "1", GH_NO_UPDATE_NOTIFIER: "1", NO_COLOR: "1" })
    stdout: StdioCollector { id: fetchOut; waitForEnd: true }
    stderr: StdioCollector { id: fetchErr; waitForEnd: true }
    onExited: function(exitCode) {
      var next = exitCode === 0 ? Model.parseResponse(fetchOut.text, Date.now()) : null
      if (next) {
        root.snapshot = next
        root.error = ""
        root.failures = 0
        root.clearDayDetails()
        cacheFile.setText(Model.serializeCache(next))
      } else {
        root.error = Model.failureReason(exitCode, fetchErr.text)
        root.failures++
      }
    }
  }

  Process {
    id: dayProc
    environment: ({ GH_PROMPT_DISABLED: "1", GH_NO_UPDATE_NOTIFIER: "1", NO_COLOR: "1" })
    stdout: StdioCollector { id: dayOut; waitForEnd: true }
    stderr: StdioCollector { id: dayErr; waitForEnd: true }
    onExited: function(exitCode) {
      var finishedKey = root.loadingDayKey
      var cancelled = root.dayCancelled
      root.loadingDayKey = ""
      root.dayCancelled = false
      var superseded = root.pendingDayKey !== ""
      if (exitCode === 0 && finishedKey !== "" && !cancelled && !superseded) {
        var parsed = Model.parseDayDetails(dayOut.text, root.snapshot ? root.snapshot.login : "")
        if (parsed) root.storeDayDetails(finishedKey, parsed)
        else root.dayErrorKey = finishedKey
      } else if (!cancelled && !superseded && finishedKey !== "") {
        root.dayErrorKey = finishedKey
      }
      if (root.pendingDayKey !== "") root.startPendingDayFetch()
    }
  }

  // Only this user's to read: the counts include private work.
  Process {
    running: true
    command: ["mkdir", "-p", "-m", "700", "--", root.cacheDir]
    onExited: cacheFile.path = root.cacheDir + "/contributions.json"
  }

  FileView {
    id: cacheFile
    atomicWrites: true
    printErrors: false
    onLoaded: root.finishCacheRead(text())
    onLoadFailed: root.finishCacheRead("")
  }

  ShellIpc {
    target: "martcm.commit-graph"

    function refresh(): void { root.refresh() }
  }
}
