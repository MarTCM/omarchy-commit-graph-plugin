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

  property var hoveredDay: null
  readonly property var describedDay: hoveredDay || Model.recentDays(snapshot, 1, widget.todayKey)[0] || null

  function number(value) {
    return Commons.I18n.formatNumber(value)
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
      width: parent.width
      height: Math.max(heading.height, profileButton.height)
      // With nothing to show and nothing on its way, the error says it all.
      visible: !!root.snapshot || root.widget.error === "" || root.widget.loading

      Column {
        id: heading
        anchors.left: parent.left
        anchors.right: profileButton.left
        anchors.rightMargin: Style.space(12)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(2)

        Label {
          width: parent.width
          wrapMode: Text.Wrap
          font.pixelSize: Style.font.subtitle
          font.bold: true
          text: root.snapshot
            ? strings.tn("card.total", root.snapshot.total).arg(root.number(root.snapshot.total))
            : strings.t("loading")
        }

        Label {
          width: parent.width
          elide: Text.ElideRight
          visible: text !== ""
          color: root.dim
          text: root.widget.loading ? strings.t("card.updating")
            : root.snapshot && root.snapshot.fetchedAt > 0
              ? strings.t("card.updated").arg(new Date(root.snapshot.fetchedAt).toLocaleString(root.formatLocale, Locale.ShortFormat))
              : ""
        }
      }

      Button {
        id: profileButton
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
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

    Label {
      width: parent.width
      visible: text !== ""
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
                width: root.cell
                height: root.cell
                radius: Math.round(root.cell * 0.2)
                color: modelData ? root.widget.levelColor(modelData.level) : "transparent"
                border.width: modelData && root.hoveredDay && modelData.date === root.hoveredDay.date ? 1 : 0
                border.color: root.foreground
              }
            }
          }
        }
      }

      MouseArea {
        anchors.fill: grid
        hoverEnabled: true
        acceptedButtons: Qt.NoButton
        // The gap after a square counts as that square, so moving across the
        // grid doesn't flicker.
        onPositionChanged: function(mouse) {
          var week = root.columns[Math.floor(mouse.x / root.pitch)]
          root.hoveredDay = (week && week[Math.floor(mouse.y / root.pitch)]) || null
        }
        onExited: root.hoveredDay = null
      }
    }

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

    PanelSeparator { width: parent.width; visible: stats.visible }

    Row {
      id: stats
      width: parent.width
      visible: !!root.snapshot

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
  }
}
