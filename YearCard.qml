import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// The full year: GitHub's grid, the day under the pointer spelled out below
// it, and the numbers people look for.
Item {
  id: root

  // The bar widget, for its data and colors.
  required property var widget
  // How much room the screen leaves, or 0 when that isn't known.
  property real availableWidth: 0

  readonly property var snapshot: widget.snapshot
  readonly property color foreground: Commons.Color.popups.text
  readonly property color dim: Util.mix(foreground, Commons.Color.popups.background, 0.35)
  readonly property var formatLocale: Qt.locale(Commons.I18n.formatLocale)

  readonly property int cell: Style.space(9)
  readonly property int gap: Style.space(2)
  readonly property int pitch: cell + gap
  // A narrow screen shows fewer weeks rather than cutting the newest ones off.
  readonly property int weeks: availableWidth > 0
    ? Math.max(12, Math.min(53, Math.floor((availableWidth - weekdayNames.width - Style.space(6) + gap) / pitch))) : 53
  readonly property var columns: Model.yearGrid(snapshot, weeks, widget.todayKey)
  readonly property var streaks: widget.streaks

  property string hoveredDate: ""
  readonly property var describedDay: {
    if (hoveredDate !== "") {
      var days = snapshot ? snapshot.days : null
      if (days) {
        for (var i = 0; i < days.length; i++)
          if (days[i].date === hoveredDate) return days[i]
      }
      return { date: hoveredDate, count: 0, level: 0 }
    }
    return Model.recentDays(snapshot, 1, widget.todayKey)[0] || null
  }
  readonly property string describedDate: describedDay ? describedDay.date : ""
  readonly property var dayDetails: describedDate !== "" && widget.dayDetailsCache
    ? (widget.dayDetailsCache[describedDate] || null) : null
  readonly property var visibleDayRepos: dayDetails && dayDetails.repos ? dayDetails.repos.slice(0, 5) : []
  readonly property int hiddenDayRepoCount: dayDetails && dayDetails.repos
    ? Math.max(0, dayDetails.repos.length - visibleDayRepos.length) : 0
  readonly property bool dayHasCount: !!snapshot && !!describedDay && describedDay.count > 0
  readonly property bool dayHasActivity: !!dayDetails && (visibleDayRepos.length > 0 || dayDetails.otherPrivate > 0)
  readonly property bool dayIsEmpty: dayHasCount && !!dayDetails && !dayHasActivity
  readonly property bool dayFetching: describedDate !== "" && !!(widget.loadingDayKeys && widget.loadingDayKeys[describedDate])
  readonly property bool dayFailed: describedDate !== "" && !!(widget.dayErrors && widget.dayErrors[describedDate])
  readonly property string wantedDate: dayHasCount && !dayDetails && !dayFetching && !dayFailed ? describedDate : ""
  readonly property bool dayIsLoading: dayHasCount && !dayDetails && (dayFetchTimer.running || dayFetching)
  readonly property bool dayHasError: dayHasCount && !dayDetails && !dayIsLoading && dayFailed
  readonly property string breakdownText: {
    var entries = Model.breakdownEntries(root.snapshot ? root.snapshot.breakdown : null)
    if (entries.length === 0) return ""
    var parts = []
    for (var i = 0; i < entries.length; i++)
      parts.push(strings.tn(entries[i].key, entries[i].count).arg(root.number(entries[i].count)))
    return parts.join(strings.t("breakdown.separator"))
  }

  function repoSummary(repo) {
    var entries = Model.repoActivityEntries(repo)
    var parts = []
    for (var i = 0; i < entries.length; i++) {
      var entry = entries[i]
      parts.push(entry.count > 0
        ? strings.tn(entry.key, entry.count).arg(root.number(entry.count))
        : strings.t(entry.key))
    }
    return parts.join(strings.t("day.itemSeparator"))
  }

  onHoveredDateChanged: widget.clearDayError(hoveredDate !== "" ? hoveredDate : widget.todayKey)
  onWantedDateChanged: {
    if (wantedDate !== "") dayFetchTimer.restart()
    else dayFetchTimer.stop()
  }
  Component.onCompleted: widget.clearDayError(widget.todayKey)
  Component.onDestruction: dayFetchTimer.stop()

  Timer {
    id: dayFetchTimer
    repeat: false
    interval: root.hoveredDate !== "" ? 280 : 50
    onTriggered: if (root.wantedDate !== "") root.widget.requestDayDetails(root.wantedDate)
  }

  function number(value) {
    return Commons.I18n.formatNumber(value)
  }

  function dayAt(x, y) {
    if (x < 0 || y < 0) return null
    var week = root.columns[Math.floor(x / root.pitch)]
    return (week && week[Math.floor(y / root.pitch)]) || null
  }

  function dayText(day) {
    if (!day) return ""
    var date = Model.localDate(day.date).toLocaleDateString(root.formatLocale, Locale.LongFormat)
    return day.count > 0
      ? strings.tn("card.day", day.count).arg(root.number(day.count)).arg(date)
      : strings.t("card.dayNone").arg(date)
  }

  function streakText(length) {
    return strings.tn("stat.days", length).arg(root.number(length))
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  implicitWidth: chart.width
  implicitHeight: column.implicitHeight

  component Label: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.bodySmall
  }

  Column {
    id: column
    width: parent.width
    spacing: Style.space(12)

    Item {
      id: header
      width: parent.width
      height: Math.max(heading.height, actions.height)
      readonly property bool showErrorInHeader: !root.snapshot && !root.widget.loading && root.widget.errorText !== ""

      Column {
        id: heading
        anchors.left: parent.left
        anchors.right: actions.left
        anchors.rightMargin: Style.space(12)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(2)

        Label {
          width: parent.width
          wrapMode: Text.Wrap
          font.pixelSize: header.showErrorInHeader ? Style.font.bodySmall : Style.font.subtitle
          font.bold: !header.showErrorInHeader
          color: header.showErrorInHeader ? Commons.Color.urgent : root.foreground
          text: header.showErrorInHeader
            ? root.widget.errorText
            : root.snapshot
              ? strings.tn("card.total", root.snapshot.total).arg(root.number(root.snapshot.total))
              : strings.t("loading")
        }

        Label {
          width: parent.width
          elide: Text.ElideRight
          visible: text !== ""
          color: root.dim
          text: header.showErrorInHeader ? ""
            : root.widget.loading ? strings.t("card.updating")
            : root.snapshot && root.snapshot.fetchedAt > 0
              ? strings.t("card.updated").arg(new Date(root.snapshot.fetchedAt).toLocaleString(root.formatLocale, Locale.ShortFormat))
              : ""
        }
      }

      Row {
        id: actions
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(6)

        readonly property real buttonHeight: Math.max(refreshButton.implicitHeight, profileButton.implicitHeight)

        Button {
          id: refreshButton
          horizontalPadding: Style.spacing.controlPaddingY
          width: Math.max(actions.buttonHeight, implicitWidth)
          height: actions.buttonHeight
          bordered: true
          foreground: root.foreground
          iconText: "󰑐"
          iconSpinning: root.widget.loading
          tooltipText: strings.t("card.refresh")
          onClicked: root.widget.refresh()
        }

        Button {
          id: profileButton
          height: actions.buttonHeight
          visible: !!root.snapshot && root.snapshot.login !== ""
          bordered: true
          foreground: root.foreground
          text: strings.t("card.open")
          onClicked: {
            root.widget.openProfile()
            root.widget.close()
          }
        }
      }
    }

    Label {
      width: parent.width
      visible: text !== "" && !header.showErrorInHeader
      wrapMode: Text.Wrap
      color: Commons.Color.urgent
      text: root.widget.errorText
    }

    // Time runs left to right here in every language, as on GitHub.
    Item {
      id: chart
      LayoutMirroring.enabled: false
      LayoutMirroring.childrenInherit: true
      width: weekdayNames.width + Style.space(6) + grid.width
      height: grid.y + grid.height

      Repeater {
        model: Model.monthLabels(root.columns, 3)

        Label {
          required property var modelData
          x: grid.x + modelData.column * root.pitch
          color: root.dim
          font.pixelSize: Style.font.caption
          text: root.formatLocale.standaloneMonthName(modelData.month, Locale.ShortFormat)
        }
      }

      Item {
        id: weekdayNames
        y: grid.y
        // Whole pixels, or every square after it is drawn blurred.
        width: Math.ceil(childrenRect.width)
        height: grid.height

        Repeater {
          model: [1, 3, 5]

          Label {
            required property int modelData
            y: modelData * root.pitch + (root.cell - height) / 2
            color: root.dim
            font.pixelSize: Style.font.caption
            text: root.formatLocale.standaloneDayName(modelData, Locale.ShortFormat)
          }
        }
      }

      Row {
        id: grid
        x: weekdayNames.width + Style.space(6)
        y: Style.font.caption + Style.space(6)
        spacing: root.gap
        opacity: root.widget.error !== "" ? 0.6 : 1

        Repeater {
          model: root.columns

          Column {
            id: week
            required property var modelData
            spacing: root.gap

            Repeater {
              model: week.modelData

              Rectangle {
                required property var modelData
                readonly property bool isHovered: !!modelData && root.hoveredDate === modelData.date
                readonly property bool isTodayAtRisk: !!modelData && root.widget.streakAtRisk && modelData.date === root.widget.todayKey
                width: root.cell
                height: root.cell
                radius: Math.round(root.cell * 0.2)
                color: modelData ? root.widget.levelColor(modelData.level) : "transparent"
                border.width: isHovered || isTodayAtRisk ? 1 : 0
                border.color: isHovered ? root.foreground : Util.alpha(Commons.Color.accent, 0.75)
              }
            }
          }
        }
      }

      MouseArea {
        anchors.fill: grid
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        cursorShape: root.hoveredDate !== "" && root.snapshot && root.snapshot.login !== ""
          ? Qt.PointingHandCursor : Qt.ArrowCursor
        // The gap after a square counts as that square, so moving across the
        // grid doesn't flicker.
        onPositionChanged: function(mouse) {
          var day = root.dayAt(mouse.x, mouse.y)
          root.hoveredDate = day ? day.date : ""
        }
        onExited: root.hoveredDate = ""
        onClicked: function(mouse) {
          var day = root.dayAt(mouse.x, mouse.y)
          if (day && root.snapshot && root.snapshot.login !== "") {
            root.widget.openProfile(day.date)
            root.widget.close()
          }
        }
      }
    }

    Column {
      width: parent.width
      spacing: Style.space(6)

      Item {
        width: parent.width
        // Room for two lines where the longest date needs them, so the card
        // doesn't jump as the pointer moves.
        height: Math.max(dayLabel.height, legend.height, width < Style.space(480) ? Style.font.bodySmall * 2.8 : 0)

        Label {
          id: dayLabel
          anchors.left: parent.left
          anchors.right: legend.left
          anchors.rightMargin: Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          wrapMode: Text.Wrap
          text: root.snapshot ? root.dayText(root.describedDay) : ""
        }

        Row {
          id: legend
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: root.gap

          Label {
            color: root.dim
            font.pixelSize: Style.font.caption
            rightPadding: Style.space(3)
            text: strings.t("card.less")
          }

          Repeater {
            model: 5

            Rectangle {
              required property int index
              anchors.verticalCenter: parent.verticalCenter
              width: root.cell
              height: root.cell
              radius: Math.round(root.cell * 0.2)
              color: root.widget.levelColor(index)
            }
          }

          Label {
            color: root.dim
            font.pixelSize: Style.font.caption
            leftPadding: Style.space(3)
            text: strings.t("card.more")
          }
        }
      }

      Item {
        id: activityArea
        width: parent.width
        visible: !!root.snapshot
        readonly property real minRowHeight: Style.font.caption + Style.space(10)
        height: Math.max(minRowHeight, root.dayHasActivity ? activityFlow.implicitHeight : 0)

        Flow {
          id: activityFlow
          width: parent.width
          spacing: Style.space(6)
          visible: root.dayHasActivity

          Repeater {
            model: root.visibleDayRepos

            Rectangle {
              required property var modelData
              color: Util.alpha(root.foreground, 0.07)
              radius: Style.space(4)
              height: pillRow.implicitHeight + Style.space(6)
              width: Math.min(activityFlow.width, pillRow.implicitWidth + Style.space(12))

              Row {
                id: pillRow
                anchors.centerIn: parent
                spacing: Style.space(5)

                Label {
                  text: modelData.displayName
                  color: root.foreground
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  elide: Text.ElideRight
                  width: Math.min(implicitWidth, Math.max(Style.space(60), activityFlow.width - Style.space(24) - summaryLabel.implicitWidth))
                }

                Label {
                  id: summaryLabel
                  text: root.repoSummary(modelData)
                  color: root.dim
                  font.pixelSize: Style.font.caption
                }
              }
            }
          }

          Rectangle {
            visible: root.hiddenDayRepoCount > 0
            color: Util.alpha(root.foreground, 0.05)
            radius: Style.space(4)
            height: moreReposLabel.implicitHeight + Style.space(6)
            width: moreReposLabel.implicitWidth + Style.space(12)

            Label {
              id: moreReposLabel
              anchors.centerIn: parent
              color: root.dim
              font.pixelSize: Style.font.caption
              text: strings.t("day.moreRepos").arg(root.number(root.hiddenDayRepoCount))
            }
          }

          Rectangle {
            visible: !!root.dayDetails && root.dayDetails.otherPrivate > 0
            color: Util.alpha(root.foreground, 0.05)
            radius: Style.space(4)
            height: otherPrivateLabel.implicitHeight + Style.space(6)
            width: otherPrivateLabel.implicitWidth + Style.space(12)

            Label {
              id: otherPrivateLabel
              anchors.centerIn: parent
              color: root.dim
              font.pixelSize: Style.font.caption
              text: root.dayDetails && root.dayDetails.otherPrivate > 0
                ? strings.tn("breakdown.restricted", root.dayDetails.otherPrivate).arg(root.number(root.dayDetails.otherPrivate))
                : ""
            }
          }
        }

        Label {
          anchors.verticalCenter: parent.verticalCenter
          visible: root.dayIsLoading || root.dayHasError || root.dayIsEmpty
          color: root.dim
          font.pixelSize: Style.font.caption
          text: root.dayIsLoading ? strings.t("day.loading")
            : root.dayHasError ? strings.t("day.error")
            : strings.t("day.empty")

          MouseArea {
            anchors.fill: parent
            enabled: root.dayHasError
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: if (root.describedDay && root.describedDay.count > 0) root.widget.requestDayDetails(root.describedDay.date)
          }
        }
      }
    }

    PanelSeparator { width: parent.width; visible: footer.visible }

    Column {
      id: footer
      width: parent.width
      visible: !!root.snapshot
      spacing: Style.space(8)

      Row {
        id: stats
        width: parent.width

        Repeater {
          model: [
            { label: "stat.today", value: root.number(root.widget.todayCount) },
            { label: "stat.current", value: root.streakText(root.streaks.current) },
            { label: "stat.longest", value: root.streakText(root.streaks.longest) },
            { label: "stat.best", value: root.number(Model.bestCount(root.snapshot)) }
          ]

          Column {
            required property var modelData
            width: stats.width / 4
            rightPadding: Style.space(8)
            spacing: Style.space(2)

            Label {
              width: parent.width - parent.rightPadding
              elide: Text.ElideRight
              font.pixelSize: Style.font.title
              font.bold: true
              text: modelData.value
            }

            Label {
              width: parent.width - parent.rightPadding
              wrapMode: Text.Wrap
              color: root.dim
              text: strings.t(modelData.label)
            }
          }
        }
      }

      Label {
        width: parent.width
        visible: text !== ""
        wrapMode: Text.Wrap
        color: root.dim
        text: root.breakdownText
      }
    }
  }
}
