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
  readonly property int maxDayCache: 400
  readonly property int maxDayRequests: 3
  property var dayDetailsCache: ({})
  property var dayCacheOrder: []
  property int dayCacheEpoch: 0
  property var activeDayProcs: ({})
  property var pendingDayKeys: []
  property var evictedDayKeys: ({})
  property var loadingDayKeys: ({})
  property var dayErrors: ({})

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

  function withKey(mapObj, key, present) {
    var next = {}
    for (var k in mapObj) if (k !== key) next[k] = mapObj[k]
    if (present) next[key] = true
    return next
  }

  function clearDayError(dateKey) {
    if (dateKey && dayErrors[dateKey]) dayErrors = withKey(dayErrors, dateKey, false)
  }

  function storeDayDetails(dateKey, details) {
    var next = {}
    for (var k in dayDetailsCache) next[k] = dayDetailsCache[k]
    var order = dayCacheOrder.filter(function(item) { return item !== dateKey })
    order.push(dateKey)
    while (order.length > maxDayCache) delete next[order.shift()]
    next[dateKey] = details
    dayCacheOrder = order
    dayDetailsCache = next
  }

  function stopDayProc(dateKey) {
    var proc = activeDayProcs[dateKey]
    if (!proc) return
    delete activeDayProcs[dateKey]
    loadingDayKeys = withKey(loadingDayKeys, dateKey, false)
    proc.cancelled = true
    proc.running = false
  }

  function clearDayDetails() {
    dayCacheEpoch++
    var procs = activeDayProcs
    activeDayProcs = ({})
    pendingDayKeys = []
    evictedDayKeys = ({})
    for (var k in procs) {
      if (procs[k]) {
        procs[k].cancelled = true
        procs[k].running = false
      }
    }
    loadingDayKeys = ({})
    dayDetailsCache = ({})
    dayCacheOrder = []
    dayErrors = ({})
  }

  function startDayProc(dateKey, range) {
    var cmd = ["timeout", "--kill-after=5", "15", "gh", "api", "graphql", "--hostname", "github.com"]
    if (snapshot.viewerId && snapshot.login) {
      var sq = "author:" + snapshot.login + " is:private created:" + range.from + ".." + range.to
      cmd.push("-f", "query=" + fullDayQuery, "-f", "from=" + range.from, "-f", "to=" + range.to,
        "-f", "since=" + range.from, "-f", "until=" + range.to, "-f", "vid=" + snapshot.viewerId, "-f", "sq=" + sq)
    } else {
      cmd.push("-f", "query=" + basicDayQuery, "-f", "from=" + range.from, "-f", "to=" + range.to)
    }
    var proc = dayProcessComponent.createObject(root, {
      epoch: dayCacheEpoch,
      dateKey: dateKey,
      range: range,
      command: cmd
    })
    if (!proc) {
      dayErrors = withKey(dayErrors, dateKey, true)
      loadingDayKeys = withKey(loadingDayKeys, dateKey, false)
      return
    }
    activeDayProcs[dateKey] = proc
    loadingDayKeys = withKey(loadingDayKeys, dateKey, true)
    if (dayErrors[dateKey]) dayErrors = withKey(dayErrors, dateKey, false)
    proc.running = true
  }

  function drainPendingDayKeys() {
    while (Object.keys(activeDayProcs).length < maxDayRequests && pendingDayKeys.length > 0) {
      var nextKey = pendingDayKeys.shift()
      var range = snapshot && !dayDetailsCache[nextKey] ? Model.dayRange(nextKey) : null
      if (!range) loadingDayKeys = withKey(loadingDayKeys, nextKey, false)
      else startDayProc(nextKey, range)
    }
    if (Object.keys(activeDayProcs).length === 0 && pendingDayKeys.length === 0) evictedDayKeys = ({})
  }

  function fetchDayDetails(dateKey) {
    if (!dateKey || !snapshot || dayDetailsCache[dateKey]) return
    if (activeDayProcs[dateKey]) {
      var active = activeDayProcs[dateKey]
      delete activeDayProcs[dateKey]
      activeDayProcs[dateKey] = active
      return
    }
    var range = pendingDayKeys.indexOf(dateKey) === -1 ? Model.dayRange(dateKey) : null
    if (!range) return

    var activeKeys = Object.keys(activeDayProcs)
    if (activeKeys.length >= maxDayRequests) {
      var victim = ""
      if (!evictedDayKeys[dateKey]) {
        for (var i = 0; i < activeKeys.length; i++) {
          if (!evictedDayKeys[activeKeys[i]]) { victim = activeKeys[i]; break }
        }
      }
      if (victim !== "") {
        evictedDayKeys[victim] = true
        stopDayProc(victim)
      } else {
        pendingDayKeys.push(dateKey)
        loadingDayKeys = withKey(loadingDayKeys, dateKey, true)
        if (dayErrors[dateKey]) dayErrors = withKey(dayErrors, dateKey, false)
        return
      }
    }
    startDayProc(dateKey, range)
  }

  Component.onDestruction: clearDayDetails()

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
        root.clearDayDetails()
        root.snapshot = next
        root.error = ""
        root.failures = 0
        cacheFile.setText(Model.serializeCache(next))
      } else {
        root.error = Model.failureReason(exitCode, fetchErr.text)
        root.failures++
      }
    }
  }

  // One Process per in-flight day fetch with an immutable epoch and a
  // stdout+exit barrier, so concurrent days, refreshes, and multiple monitors
  // can never drop or cross-contaminate a response.
  Component {
    id: dayProcessComponent

    Process {
      id: proc
      required property int epoch
      required property string dateKey
      required property var range
      property bool cancelled: false
      property bool streamDone: false
      property bool processExited: false
      property string collectedStdout: ""
      property int lastExitCode: 0
      environment: ({ GH_PROMPT_DISABLED: "1", GH_NO_UPDATE_NOTIFIER: "1", NO_COLOR: "1" })

      function maybeFinish() {
        if (!streamDone || !processExited) return
        if (cancelled) {
          proc.destroy()
          return
        }
        var isCurrent = root.activeDayProcs[dateKey] === proc
        if (isCurrent) {
          delete root.activeDayProcs[dateKey]
          delete root.evictedDayKeys[dateKey]
        }
        var parsed = collectedStdout !== ""
          ? Model.parseDayDetails(collectedStdout, root.snapshot ? root.snapshot.login : "", range) : null
        if (epoch === root.dayCacheEpoch && parsed && root.snapshot
            && (lastExitCode === 0 || parsed.repos.length > 0 || parsed.otherPrivate > 0)) {
          root.storeDayDetails(dateKey, parsed)
          if (root.dayErrors[dateKey]) root.dayErrors = root.withKey(root.dayErrors, dateKey, false)
        } else if (isCurrent && epoch === root.dayCacheEpoch) {
          root.dayErrors = root.withKey(root.dayErrors, dateKey, true)
        }
        if (isCurrent) {
          root.loadingDayKeys = root.withKey(root.loadingDayKeys, dateKey, false)
          root.drainPendingDayKeys()
        }
        proc.destroy()
      }

      stdout: StdioCollector {
        waitForEnd: true
        onStreamFinished: {
          proc.collectedStdout = text
          proc.streamDone = true
          proc.maybeFinish()
        }
      }

      onExited: function(exitCode) {
        proc.lastExitCode = exitCode
        proc.processExited = true
        proc.maybeFinish()
      }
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
