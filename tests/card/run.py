#!/usr/bin/env python3
"""Offscreen Quickshell regression test for YearCard/Service day-detail loading."""
import argparse, datetime, json, os, stat, subprocess, sys, tempfile

FAKE_GH = r"""#!/usr/bin/env python3
import json, os, re, sys, time
args = sys.argv[1:]
fields = dict(args[i + 1].split("=", 1) for i in range(len(args) - 1) if args[i] == "-f" and "=" in args[i + 1])
rules = json.load(open(os.environ["TEST_GH_RULES"]))
is_cal = "contributionCalendar" in fields.get("query", "")
date_key = (re.match(r"^(\d{4}-\d{2}-\d{2})", fields.get("from", "")) or [None, ""])[1]
cnt_path = os.path.join(os.environ["TEST_GH_STATE"], "cal" if is_cal else f"day_{date_key}")
open(cnt_path, "a").write("1\n")
call = len(open(cnt_path).readlines())
with open(os.environ["TEST_GH_LOG"], "a") as lf:
    lf.write(json.dumps({"type": "cal" if is_cal else "day", "date": date_key, "call": call}) + "\n")
rule = rules["calendar"] if is_cal else rules["days"].get(date_key, rules["defaultDay"])
if isinstance(rule, list):
    rule = rule[min(call - 1, len(rule) - 1)]
time.sleep(rule.get("delayMs", 60) / 1000.0)
if is_cal:
    sys.stdout.write(open(rules["calendarFixture"]).read())
    sys.exit(0)
mode = rule.get("mode", "ok")
if mode == "fail":
    sys.stderr.write("HTTP 502 Bad Gateway\n")
    sys.exit(1)
repos = [] if mode == "empty" else [{"repository": {"nameWithOwner": f"octocat/repo-{date_key}"}, "contributions": {"totalCount": 3}}]
resp = {"data": {"viewer": {"contributionsCollection": {
    "restrictedContributionsCount": 0, "commitContributionsByRepository": repos,
    "pullRequestContributionsByRepository": [], "pullRequestReviewContributionsByRepository": [],
    "issueContributionsByRepository": [], "repositoryContributions": {"nodes": []},
}, "repositories": {"nodes": []}}, "search": {"nodes": []}}}
sys.stdout.write(json.dumps(resp))
"""

QML_TEMPLATE = r"""
import QtQuick
import Quickshell
import qs.Commons

ShellRoot {
  id: root
  property var svc: null
  property var widget: null

  QtObject { id: mockShell; function serviceFor(id) { return id === "martcm.commit-graph" ? root.svc : null } }
  QtObject {
    id: mockBar
    property var shell: mockShell
    property color barForeground: "#ffffff"
    property color urgent: "#ff5555"
    property bool vertical: false
    property int barSize: 28
    property string fontFamily: Style.font.family
    property string position: "top"
    property bool foregroundAnimationEnabled: false
    property var activePopout: null
    function requestPopout(k) { activePopout = k }
    function releasePopout(k) { if (activePopout === k) activePopout = null }
    function showTooltip(i, t) {}
    function hideTooltip(i) {}
    function moduleWidgets(m) { return [root.widget] }
  }
  FloatingWindow { id: win; implicitWidth: 900; implicitHeight: 600; Item { id: host; anchors.fill: parent } }

  function findCard(obj, depth) {
    if (!obj || depth > 14) return null
    if (obj.hasOwnProperty && ("describedDate" in obj) && ("dayIsLoading" in obj)) return obj
    var lists = [obj.children, obj.data, obj.contentItem ? obj.contentItem.children : null]
    for (var l = 0; l < lists.length; l++)
      if (lists[l]) for (var i = 0; i < lists[l].length; i++) {
        var f = findCard(lists[l][i], depth + 1); if (f) return f
      }
    return null
  }
  function hoverDate(card, dateStr) {
    if ("hoveredDate" in card) { card.hoveredDate = dateStr || ""; return }
    if (!dateStr) { card.hoveredDay = null; return }
    for (var c = 0; c < card.columns.length; c++)
      for (var r = 0; r < 7; r++)
        if (card.columns[c][r] && card.columns[c][r].date === dateStr) { card.hoveredDay = card.columns[c][r]; return }
  }
  function findActivity(item, depth) {
    if (!item || depth > 12) return null
    var kids = item.children || [], flow = null, label = null
    if (kids.length === 2) {
      for (var i = 0; i < 2; i++) {
        var s = String(kids[i])
        if (s.indexOf("QQuickFlow") !== -1) flow = kids[i]
        else if (s.indexOf("Label") !== -1 || s.indexOf("QQuickText") !== -1) label = kids[i]
      }
      if (flow && label) return { flow: flow, label: label }
    }
    for (var k = 0; k < kids.length; k++) { var f = findActivity(kids[k], depth + 1); if (f) return f }
    return null
  }
  function settled(card) {
    return !!card && !!card.describedDay && (card.describedDay.count <= 0 || (!card.dayIsLoading && (!!card.dayDetails || card.dayHasError)))
  }
  function record(name, card) {
    var act = findActivity(card, 0), d = card.dayDetails
    console.log("CHECK " + JSON.stringify({
      name: name, date: card.describedDate, details: !!d,
      firstRepo: d && d.repos && d.repos.length ? d.repos[0].name : "",
      loading: !!card.dayIsLoading, error: !!card.dayHasError,
      flowVisible: !!(act && act.flow.visible), statusVisible: !!(act && act.label.visible),
      statusText: act ? (act.label.text || "") : ""
    }))
  }
  Timer { id: t; repeat: false; property var fn: null; onTriggered: if (fn) fn() }
  function run(steps) {
    var i = 0
    function next() {
      if (i >= steps.length) { console.log("DONE"); Qt.quit(); return }
      var s = steps[i++]
      if (s.wait) {
        var end = Date.now() + (s.timeout || 5000), minAt = Date.now() + (s.min || 0)
        var poll = function() {
          var card = root.findCard(root.widget, 0)
          if (Date.now() >= minAt && (root.settled(card) || Date.now() >= end)) { s.fn(card); next(); return }
          t.interval = 40; t.fn = poll; t.restart()
        }
        t.interval = Math.max(40, s.min || 40); t.fn = poll; t.restart(); return
      }
      t.interval = Math.max(1, s.delay || 1)
      t.fn = function() { s.fn(root.findCard(root.widget, 0)); next() }
      t.restart()
    }
    next()
  }
  Component.onCompleted: {
    root.svc = Qt.createComponent("file://__PLUGIN__/Service.qml").createObject(root)
    root.widget = Qt.createComponent("file://__PLUGIN__/BarWidget.qml").createObject(host, { bar: mockBar })
    run([
      { delay: 200, fn: function() { root.widget.open() } },
      { wait: true, min: 120, fn: function(c) { root.record("today", c); root.hoverDate(c, "__D_A__") } },
      { wait: true, min: 350, fn: function(c) { root.record("loaded_to_unloaded", c); root.svc.refresh() } },
      { wait: true, min: 450, fn: function(c) { root.record("after_refresh", c); root.hoverDate(c, "__D_FAIL__") } },
      { wait: true, min: 350, fn: function(c) { root.record("error_shown", c) } },
      { delay: 400, fn: function(c) { root.record("error_no_loop", c); root.hoverDate(c, "__D_ZERO__") } },
      { delay: 60, fn: function(c) { root.hoverDate(c, "__D_FAIL__") } },
      { wait: true, min: 350, fn: function(c) { root.record("error_retried", c); root.hoverDate(c, "__D_EMPTY__") } },
      { wait: true, min: 350, fn: function(c) { root.record("empty_result", c); root.hoverDate(c, "__D_S1__") } },
      { delay: 340, fn: function(c) { root.hoverDate(c, "__D_S2__") } },
      { delay: 340, fn: function(c) { root.hoverDate(c, "__D_S3__") } },
      { wait: true, min: 800, fn: function(c) { root.record("sweep_s3", c); root.hoverDate(c, "__D_S1__") } },
      { delay: 60, fn: function(c) { root.record("sweep_back_s1", c); root.hoverDate(c, "__D_S2__") } },
      { delay: 60, fn: function(c) { root.record("sweep_back_s2", c) } }
    ])
  }
}
"""

def build_fixture(tmp):
    today = datetime.date.today()
    days, weeks, week = [], [], []
    for i in range(365):
        d = (today - datetime.timedelta(days=364 - i)).isoformat()
        cnt = 5 if i == 364 else (0 if i % 3 == 0 else (i % 5) + 1)
        lvl = 0 if cnt == 0 else min(4, cnt)
        days.append({"date": d, "count": cnt, "level": lvl})
        week.append({"date": d, "contributionCount": cnt, "contributionLevel": ["NONE","FIRST_QUARTILE","SECOND_QUARTILE","THIRD_QUARTILE","FOURTH_QUARTILE"][lvl]})
        if len(week) == 7: weeks.append({"contributionDays": week}); week = []
    if week: weeks.append({"contributionDays": week})
    now_ms = int(datetime.datetime.now(datetime.timezone.utc).timestamp() * 1000)
    cache_dir = os.path.join(tmp, "cache", "martcm.commit-graph")
    os.makedirs(cache_dir)
    json.dump({"version": 1, "login": "octocat", "viewerId": "MDQ6VXNlcjE=", "fetchedAt": now_ms - 60000, "days": days}, open(os.path.join(cache_dir, "contributions.json"), "w"))
    cal_path = os.path.join(tmp, "cal.json")
    json.dump({"data": {"viewer": {"id": "MDQ6VXNlcjE=", "login": "octocat", "contributionsCollection": {"contributionCalendar": {"weeks": weeks}}}}}, open(cal_path, "w"))
    return os.path.join(tmp, "cache"), cal_path, [d["date"] for d in days if d["count"] > 0], [d["date"] for d in days if d["count"] == 0]

def main():
    repo = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    ap = argparse.ArgumentParser()
    ap.add_argument("--plugin", default=repo)
    plugin_dir = os.path.abspath(ap.parse_args().plugin)
    with tempfile.TemporaryDirectory(prefix="commit-graph-card-test-") as tmp:
        xdg_cache, cal_path, active, zeros = build_fixture(tmp)
        d_a, d_fail, d_empty, d_s1, d_s2, d_s3 = active[-5], active[-10], active[-15], active[-20], active[-25], active[-30]
        d_zero = zeros[-3]
        bin_dir, cfg_dir = os.path.join(tmp, "bin"), os.path.join(tmp, "cfg")
        os.makedirs(bin_dir); os.makedirs(cfg_dir)
        gh_path = os.path.join(bin_dir, "gh")
        open(gh_path, "w").write(FAKE_GH); os.chmod(gh_path, stat.S_IRWXU)
        for item in os.listdir("/usr/share/omarchy/shell"):
            if item != "shell.qml":
                os.symlink(os.path.join("/usr/share/omarchy/shell", item), os.path.join(cfg_dir, item))
        qml = QML_TEMPLATE
        for k, v in [("__PLUGIN__", plugin_dir), ("__D_A__", d_a), ("__D_FAIL__", d_fail), ("__D_ZERO__", d_zero),
                     ("__D_EMPTY__", d_empty), ("__D_S1__", d_s1), ("__D_S2__", d_s2), ("__D_S3__", d_s3)]:
            qml = qml.replace(k, v)
        open(os.path.join(cfg_dir, "shell.qml"), "w").write(qml)
        rules_path, gh_log = os.path.join(tmp, "rules.json"), os.path.join(tmp, "gh.log")
        json.dump({"calendarFixture": cal_path, "calendar": {"delayMs": 60}, "defaultDay": {"delayMs": 60, "mode": "ok"}, "days": {
            d_fail: [{"delayMs": 60, "mode": "fail"}, {"delayMs": 60, "mode": "ok"}],
            d_empty: {"delayMs": 60, "mode": "empty"},
            d_s1: {"delayMs": 650, "mode": "ok"}, d_s2: {"delayMs": 650, "mode": "ok"}, d_s3: {"delayMs": 650, "mode": "ok"},
        }}, open(rules_path, "w"))
        env = {**os.environ, "QT_QPA_PLATFORM": "offscreen", "QT_QUICK_BACKEND": "software", "QT_QPA_PLATFORMTHEME": "",
               "QT_STYLE_OVERRIDE": "", "XDG_CACHE_HOME": xdg_cache, "PATH": bin_dir + ":" + os.environ["PATH"],
               "TEST_GH_RULES": rules_path, "TEST_GH_LOG": gh_log, "TEST_GH_STATE": tmp}
        proc = subprocess.run(["timeout", "30", "quickshell", "-p", cfg_dir, "--no-color"], env=env, capture_output=True, text=True)
        checks = {json.loads(l.split("CHECK ", 1)[1])["name"]: json.loads(l.split("CHECK ", 1)[1]) for l in proc.stdout.splitlines() if "CHECK " in l}
        calls = [json.loads(l) for l in open(gh_log)] if os.path.exists(gh_log) else []
        errs = []
        if "DONE" not in proc.stdout: errs.append(f"quickshell did not finish (rc={proc.returncode})")
        def req(cond, msg):
            if not cond: errs.append(msg)
        req(checks.get("loaded_to_unloaded", {}).get("firstRepo") == f"octocat/repo-{d_a}", f"loaded->unloaded failed: {checks.get('loaded_to_unloaded')}")
        req(checks.get("after_refresh", {}).get("firstRepo") == f"octocat/repo-{d_a}", f"refresh while viewing failed: {checks.get('after_refresh')}")
        req(checks.get("error_shown", {}).get("error") and checks["error_shown"].get("statusVisible"), f"error not shown: {checks.get('error_shown')}")
        req(checks.get("error_no_loop", {}).get("error") and sum(1 for c in calls if c["date"] == d_fail) == 2, f"error retry count mismatch: {checks.get('error_no_loop')}")
        req(checks.get("error_retried", {}).get("firstRepo") == f"octocat/repo-{d_fail}", f"retry failed: {checks.get('error_retried')}")
        req(checks.get("empty_result", {}).get("statusVisible") and checks["empty_result"].get("statusText") != "", f"empty result blank: {checks.get('empty_result')}")
        req(checks.get("sweep_s3", {}).get("firstRepo") == f"octocat/repo-{d_s3}", f"sweep s3 failed: {checks.get('sweep_s3')}")
        req(checks.get("sweep_back_s1", {}).get("firstRepo") == f"octocat/repo-{d_s1}" and not checks["sweep_back_s1"].get("loading"), f"sweep back s1 not cached: {checks.get('sweep_back_s1')}")
        req(checks.get("sweep_back_s2", {}).get("firstRepo") == f"octocat/repo-{d_s2}" and not checks["sweep_back_s2"].get("loading"), f"sweep back s2 not cached: {checks.get('sweep_back_s2')}")
        if errs:
            for e in errs: print("FAIL:", e)
            sys.exit(1)
        print(f"PASS: all {len(checks)} card checks passed ({len(calls)} gh calls)")

if __name__ == "__main__":
    main()
