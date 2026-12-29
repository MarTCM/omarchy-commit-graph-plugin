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

  property bool cacheRead: false
  property int failures: 0
  property double lastAttemptMs: 0

  readonly property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache") + "/martcm.commit-graph"
  readonly property int intervalMs: Math.max(5, refreshMinutes) * 60000
  readonly property bool online: Networking.connectivity === NetworkConnectivity.Full

  readonly property string query: "query($from: DateTime!, $to: DateTime!) { viewer { login"
    + " contributionsCollection(from: $from, to: $to) {"
    + " totalCommitContributions totalPullRequestContributions"
    + " totalPullRequestReviewContributions totalIssueContributions"
    + " totalRepositoryContributions restrictedContributionsCount"
    + " contributionCalendar { weeks {"
    + " contributionDays { date contributionCount contributionLevel } } } } } }"

  function refresh() {
    if (!cacheRead || fetchProc.running) return
    var range = Model.queryRange(new Date())
    lastAttemptMs = Date.now()
    fetchProc.command = ["timeout", "--kill-after=5", "30", "gh", "api", "graphql", "--hostname", "github.com",
      "-f", "query=" + query, "-f", "from=" + range.from, "-f", "to=" + range.to]
    fetchProc.running = true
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
        cacheFile.setText(Model.serializeCache(next))
      } else {
        root.error = Model.failureReason(exitCode, fetchErr.text)
        root.failures++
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
