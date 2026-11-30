import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons

// Settings and About, a card in the middle of the focused screen. Opened from
// the menu button's right-click menu or `omarchy-shell spacedock settings`;
// Escape or a click outside closes it. Every change is written at once.
PanelWindow {
  id: panel

  required property var dock
  readonly property var config: dock.config
  function t(key, a1, a2) { return panel.dock.t(key, a1, a2) }

  // Opens on the screen in front at the moment it opens.
  property var openedOn: null
  screen: openedOn
  visible: dock.settingsOpen && !!openedOn
  Connections {
    target: panel.dock
    function onSettingsOpenChanged() {
      if (!panel.dock.settingsOpen) return
      var name = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
      var list = Quickshell.screens
      panel.openedOn = list.find(function(s) { return s.name === name }) || list[0] || null
    }
  }

  function close() { panel.dock.settingsOpen = false }

  color: "transparent"
  WlrLayershell.namespace: "spacedock-settings"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
  exclusionMode: ExclusionMode.Ignore
  implicitWidth: card.width
  implicitHeight: card.height

  HyprlandFocusGrab {
    active: panel.visible
    windows: [panel]
    onCleared: panel.close()
  }

  readonly property int fontSize: Math.round(14 * Style.fontScale)
  readonly property int pad: Style.spacing.huge
  readonly property color text: Commons.Color.popups.text
  readonly property color muted: Util.alpha(Commons.Color.popups.text, 0.6)

  Rectangle {
    id: card
    width: Math.round(560 * Style.fontScale)
    height: column.implicitHeight + panel.pad * 2
    radius: Math.max(Style.cornerRadius, 12)
    color: Commons.Color.popups.background
    border.width: Style.normalBorderWidth
    border.color: Commons.Color.popups.border
    focus: true
    Keys.onEscapePressed: panel.close()

    Column {
      id: column
      x: panel.pad
      y: panel.pad
      width: card.width - panel.pad * 2
      spacing: Style.spacing.xxl

      // ---- header
      Item {
        width: parent.width
        height: title.implicitHeight
        Text {
          id: title
          text: panel.t("settings.title")
          color: panel.text
          font.pixelSize: Math.round(panel.fontSize * 1.5)
          font.bold: true
        }
        Text {
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          text: "✕"
          color: closeMouse.containsMouse ? Commons.Color.accent : panel.muted
          font.pixelSize: panel.fontSize * 1.2
          MouseArea {
            id: closeMouse
            anchors.fill: parent
            anchors.margins: -6
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: panel.close()
          }
        }
      }

      // ---- layout
      Heading { text: panel.t("settings.layout") }
      SwitchRow {
        label: panel.t("settings.shelf")
        hint: panel.t("settings.shelfHint")
        checked: panel.config.shelf
        onToggled: panel.dock.setOption("shelf", !panel.config.shelf)
      }
      SwitchRow {
        label: panel.t("settings.collapse")
        hint: panel.t("settings.collapseHint")
        checked: panel.config.collapse
        onToggled: panel.dock.setOption("collapse", !panel.config.collapse)
      }

      SwitchRow {
        label: panel.t("settings.previews")
        hint: panel.t("settings.previewsHint")
        checked: panel.config.previews
        onToggled: panel.dock.setOption("previews", !panel.config.previews)
      }

      // ---- workspace labels
      Heading { text: panel.t("settings.workspaces") }
      Hint { text: panel.t("settings.labelsHint") }
      Grid {
        columns: 5
        columnSpacing: Style.spacing.lg
        rowSpacing: Style.spacing.md
        Repeater {
          model: 10
          delegate: Row {
            required property int index
            readonly property int ws: index + 1
            spacing: Style.spacing.sm
            Text {
              width: panel.fontSize * 1.4
              anchors.verticalCenter: parent.verticalCenter
              horizontalAlignment: Text.AlignRight
              text: parent.ws
              color: panel.muted
              font.pixelSize: panel.fontSize
            }
            Field {
              width: panel.fontSize * 4
              maximumLength: 4
              horizontalAlignment: TextInput.AlignHCenter
              value: panel.config.labels[String(parent.ws)] || ""
              onCommitted: function(text) { panel.dock.setLabel(parent.ws, text.trim()) }
            }
          }
        }
      }

      // ---- folders
      Heading { text: panel.t("settings.folders") }
      Column {
        width: parent.width
        spacing: Style.spacing.sm
        Repeater {
          model: panel.config.folders
          delegate: Item {
            required property var modelData
            required property int index
            width: parent.width
            height: Math.round(panel.fontSize * 2)
            Image {
              id: folderIcon
              anchors.verticalCenter: parent.verticalCenter
              width: parent.height
              height: parent.height
              sourceSize.width: width * 2
              sourceSize.height: height * 2
              source: "file:///usr/share/icons/Adwaita/scalable/places/" + modelData.icon + ".svg"
            }
            Text {
              anchors.left: folderIcon.right
              anchors.leftMargin: Style.spacing.lg
              anchors.right: removeButton.left
              anchors.verticalCenter: parent.verticalCenter
              elide: Text.ElideMiddle
              textFormat: Text.StyledText
              text: modelData.name + "  <font color=\"" + panel.muted + "\">" + modelData.path + "</font>"
              color: panel.text
              font.pixelSize: panel.fontSize
            }
            Button {
              id: removeButton
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              label: panel.t("settings.remove")
              onClicked: panel.dock.removeFolder(index)
            }
          }
        }
        Row {
          spacing: Style.spacing.md
          Field {
            id: newFolder
            width: column.width - addButton.width - Style.spacing.md
            placeholder: panel.t("settings.folderPath")
            onCommitted: function(text) { if (text.trim()) { panel.dock.addFolder(text); newFolder.clear() } }
          }
          Button {
            id: addButton
            label: panel.t("settings.folderAdd")
            onClicked: { panel.dock.addFolder(newFolder.current); newFolder.clear() }
          }
        }
      }

      // ---- about
      Heading { text: panel.t("settings.about") }
      Column {
        width: parent.width
        spacing: Style.spacing.sm
        Text {
          text: "Spacedock  <font color=\"" + panel.muted + "\">" + panel.t("settings.version", panel.dock.version) + "</font>"
          textFormat: Text.StyledText
          color: panel.text
          font.pixelSize: panel.fontSize
          font.bold: true
        }
        Hint { text: panel.t("settings.aboutText") }
        Hint { text: panel.t("settings.license") }
        Text {
          text: panel.t("settings.repo") + " ↗"
          color: Commons.Color.accent
          font.pixelSize: panel.fontSize
          font.underline: repoMouse.containsMouse
          MouseArea {
            id: repoMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: Quickshell.execDetached(["xdg-open", "https://github.com/priard/spacedock"])
          }
        }
      }
    }
  }

  // ---- building blocks

  component Heading: Text {
    color: Commons.Color.accent
    font.pixelSize: panel.fontSize
    font.bold: true
  }

  component Hint: Text {
    width: column.width
    wrapMode: Text.WordWrap
    color: panel.muted
    font.pixelSize: Math.round(panel.fontSize * 0.9)
  }

  component SwitchRow: Item {
    id: row
    property string label
    property string hint
    property bool checked
    signal toggled()
    width: column.width
    height: Math.max(knobTrack.height, texts.implicitHeight)
    Column {
      id: texts
      width: parent.width - knobTrack.width - Style.spacing.xl
      spacing: Style.spacing.xxs
      Text { text: row.label; color: panel.text; font.pixelSize: panel.fontSize }
      Hint { width: texts.width; text: row.hint }
    }
    Rectangle {
      id: knobTrack
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: Math.round(panel.fontSize * 2.6)
      height: Math.round(panel.fontSize * 1.4)
      radius: height / 2
      color: row.checked ? Commons.Color.accent : Util.alpha(panel.text, 0.2)
      Behavior on color { ColorAnimation { duration: Style.duration(150) } }
      Rectangle {
        width: parent.height - 4
        height: width
        radius: width / 2
        y: 2
        x: row.checked ? parent.width - width - 2 : 2
        color: Commons.Color.popups.background
        Behavior on x { NumberAnimation { duration: Style.duration(150); easing.type: Easing.OutCubic } }
      }
    }
    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: row.toggled()
    }
  }

  // A one-line text field; Enter or leaving it commits.
  component Field: Rectangle {
    id: field
    property string value
    property string placeholder
    property alias maximumLength: input.maximumLength
    property alias horizontalAlignment: input.horizontalAlignment
    readonly property string current: input.text
    signal committed(string text)
    function clear() { input.text = "" }
    height: Math.round(panel.fontSize * 2)
    radius: Math.max(Style.cornerRadius, 6)
    color: Util.alpha(panel.text, 0.06)
    border.width: 1
    border.color: input.activeFocus ? Commons.Color.accent : Util.alpha(panel.text, 0.15)
    onValueChanged: if (!input.activeFocus) input.text = value
    Component.onCompleted: input.text = value
    TextInput {
      id: input
      anchors.fill: parent
      anchors.leftMargin: Style.spacing.md
      anchors.rightMargin: Style.spacing.md
      verticalAlignment: TextInput.AlignVCenter
      clip: true
      color: panel.text
      selectionColor: Commons.Color.accent
      font.pixelSize: panel.fontSize
      onAccepted: { field.committed(text); focus = false }
      onActiveFocusChanged: if (!activeFocus && text !== field.value) field.committed(text)
      Keys.onEscapePressed: panel.close()
      Text {
        anchors.fill: parent
        verticalAlignment: Text.AlignVCenter
        visible: !input.text && !input.activeFocus
        text: field.placeholder
        color: panel.muted
        font.pixelSize: panel.fontSize
      }
    }
  }

  component Button: Rectangle {
    id: button
    property string label
    signal clicked()
    width: buttonText.implicitWidth + Style.spacing.xl * 2
    height: Math.round(panel.fontSize * 2)
    radius: Math.max(Style.cornerRadius, 6)
    color: buttonMouse.containsMouse ? Style.hoverFill : Util.alpha(panel.text, 0.06)
    border.width: 1
    border.color: Util.alpha(panel.text, 0.15)
    Text {
      id: buttonText
      anchors.centerIn: parent
      text: button.label
      color: panel.text
      font.pixelSize: panel.fontSize
    }
    MouseArea {
      id: buttonMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: button.clicked()
    }
  }
}
