import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// The last two weeks as a strip of squares with today's count beside it.
// Left click opens the year, middle click refreshes, right click opens the
// GitHub profile.
BarWidget {
  id: root
  moduleName: "martcm.commit-graph"

  // ---- Where the numbers come from. The shell runs one service for every
  //      monitor's widget. A replacement bar doesn't hand it out, so there
  //      the widget runs a copy of its own.
  readonly property var sharedService: bar && bar.shell && typeof bar.shell.serviceFor === "function"
    ? bar.shell.serviceFor(moduleName) : null
  readonly property var service: sharedService || ownService.item
  property bool sharedServiceMissing: false

  property var snapshot: service ? service.snapshot : null
  property string error: service ? service.error : ""
  property bool loading: service ? service.loading : false
  property string todayKey: service ? service.todayKey : Model.dateKey(new Date())
  property var dayDetailsCache: service ? service.dayDetailsCache : ({})
  property var loadingDayKeys: service ? service.loadingDayKeys : ({})
  property var dayErrors: service ? service.dayErrors : ({})

  // ---- Settings, from this widget's entry in shell.json.
  readonly property int dayCount: Model.boundedInteger(setting("days", 14), 14, 3, 30)
  readonly property bool showCount: setting("showCount", true) !== false
  readonly property int refreshMinutes: Model.boundedInteger(setting("refreshMinutes", 30), 30, 5, 1440)

  readonly property var days: Model.recentDays(snapshot, dayCount, todayKey)
  readonly property int todayCount: days.length > 0 ? days[days.length - 1].count : 0
  readonly property var streaks: Model.streaks(snapshot, todayKey)
  readonly property bool streakAtRisk: !!snapshot && error === "" && Model.isStreakAtRisk(streaks, todayCount)
  readonly property color foreground: bar ? bar.barForeground : Commons.Color.foreground

  readonly property string errorText: error !== "" ? strings.t("error." + error) : ""
  readonly property string todayText: todayCount > 0
    ? strings.tn("today", todayCount).arg(Commons.I18n.formatNumber(todayCount))
    : strings.t("todayNone")
  readonly property string tooltip: {
    if (errorText !== "") return errorText
    if (!snapshot) return strings.t("loading")
    if (streaks.current < 2) return todayText
    var streakLine = streakAtRisk
      ? strings.tn("streakAtRisk", streaks.current).arg(Commons.I18n.formatNumber(streaks.current))
      : strings.tn("streak", streaks.current).arg(Commons.I18n.formatNumber(streaks.current))
    return todayText + "\n" + streakLine
  }

  // Shades of the theme's accent. The lowest starts well clear of an empty
  // day: most active days sit there, and they should show.
  function levelColor(level) {
    if (level <= 0) return Util.alpha(foreground, 0.12)
    return Util.mix(Commons.Color.background, Commons.Color.accent, [0.5, 0.67, 0.84, 1][Math.min(level, 4) - 1])
  }

  function refresh() {
    if (service) service.refresh()
  }

  function requestDayDetails(dateKey) {
    if (service) service.fetchDayDetails(dateKey)
  }

  function clearDayError(dateKey) {
    if (service) service.clearDayError(dateKey)
  }

  function openProfile(dateKey) {
    var url = snapshot ? Model.profileUrl(snapshot.login, dateKey) : ""
    if (url !== "") Util.execArgv(["omarchy-launch-browser", url])
  }

  // ---- The card. open/close/opened is what `omarchy-shell shell toggle`
  //      looks for, so a hotkey can open it too.
  property bool popupOpen: false
  readonly property bool opened: popupOpen

  function open() {
    if (error !== "") refresh()
    popupOpen = true
  }

  function close() { popupOpen = false }

  readonly property real openPanelIndicatorWidth: strip.width
  readonly property real openPanelIndicatorHeight: strip.height

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Timer {
    interval: 2000
    running: !!root.bar && !root.sharedService
    onTriggered: root.sharedServiceMissing = true
  }

  Loader {
    id: ownService
    active: root.sharedServiceMissing && !root.sharedService
    source: active ? Qt.resolvedUrl("Service.qml") : ""
    visible: false
  }

  Binding {
    target: root.service
    property: "refreshMinutes"
    value: root.refreshMinutes
    when: !!root.service
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    labelVisible: false
    hasVisualContent: true
    dimmed: root.error !== ""
    tooltipText: root.popupOpen ? "" : root.tooltip
    fixedWidth: root.vertical ? -1 : content.width + Style.space(12)
    fixedHeight: root.vertical ? content.height + Style.space(12) : -1

    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.openProfile()
      else if (mouseButton === Qt.MiddleButton) root.refresh()
      else if (root.popupOpen) root.close()
      else root.open()
    }

    Grid {
      id: content
      anchors.centerIn: parent
      columns: root.vertical ? 1 : 2
      spacing: Style.space(6)
      horizontalItemAlignment: Grid.AlignHCenter
      verticalItemAlignment: Grid.AlignVCenter
      scale: button.pressScale

      Grid {
        id: strip
        columns: root.vertical ? 1 : Math.max(1, root.days.length)
        spacing: Style.space(2)

        readonly property int cell: Math.max(4, Math.round(root.barSize * 0.31))

        Repeater {
          model: root.days

          Rectangle {
            required property var modelData
            required property int index
            readonly property bool atRisk: root.streakAtRisk && index === root.days.length - 1
            width: strip.cell
            height: strip.cell
            radius: Math.round(strip.cell * 0.2)
            color: root.levelColor(modelData.level)
            border.width: atRisk ? 1 : 0
            border.color: Util.alpha(Commons.Color.accent, 0.75)
          }
        }
      }

      Text {
        visible: root.showCount
        textFormat: Text.PlainText
        text: root.snapshot ? Commons.I18n.formatNumber(root.todayCount) : "–"
        color: root.foreground
        font.family: root.bar ? root.bar.fontFamily : Style.font.family
        font.pixelSize: Style.font.body
        // A busy day has to fit the width of a vertical bar.
        width: root.vertical ? root.barSize - Style.space(4) : implicitWidth
        fontSizeMode: root.vertical ? Text.HorizontalFit : Text.FixedSize
        minimumPixelSize: 6
        horizontalAlignment: Text.AlignHCenter
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen

    readonly property real sideInsets: padding * 2 + Border.left(borderSpec) + Border.right(borderSpec)

    contentWidth: popup.fittedContentWidth((card.item ? card.item.implicitWidth : Style.space(280)) + sideInsets)
    contentHeight: popup.fittedContentHeight(card.item ? card.item.implicitHeight : 0)

    // Built when it opens: 371 squares per monitor are not worth keeping
    // around for a card that is usually closed.
    Loader {
      id: card
      anchors.fill: parent
      active: root.popupOpen || popup.visible
      sourceComponent: YearCard {
        widget: root
        availableWidth: popup.availableCardWidth > 0 ? popup.availableCardWidth - popup.sideInsets : 0
      }
    }
  }
}
