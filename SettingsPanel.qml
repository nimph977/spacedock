import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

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
  function prepareOpen() {
    if (!panel.dock.settingsOpen) return
    panel.dock.refreshOmarchyDock()
    var name = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
    var list = Quickshell.screens
    panel.openedOn = list.find(function(s) { return s.name === name }) || list[0] || null
  }
  Component.onCompleted: prepareOpen()
  Connections {
    target: panel.dock
    function onSettingsOpenChanged() { panel.prepareOpen() }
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

  // The page shown on the right; the sidebar picks it.
  property string page: "appearance"
  readonly property var pages: ["appearance", "icons", "behavior", "workspaces", "shelf", "folders", "extras", "about"]

  Rectangle {
    id: card
    width: Math.round(820 * Style.fontScale)
    height: Math.round(580 * Style.fontScale)
    radius: Model.corner(Style.cornerRadius, 12)
    color: Commons.Color.popups.background
    border.width: Style.normalBorderWidth
    border.color: Commons.Color.popups.border
    focus: true
    Keys.onEscapePressed: panel.close()

    // ---- sidebar
    Rectangle {
      id: sidebar
      width: Math.round(200 * Style.fontScale)
      height: parent.height
      radius: card.radius
      color: Util.alpha(panel.text, 0.04)
      Column {
        x: Style.spacing.lg
        y: panel.pad
        width: sidebar.width - Style.spacing.lg * 2
        spacing: Style.spacing.xs
        Text {
          textFormat: Text.PlainText
          text: panel.t("settings.title")
          color: panel.text
          font.pixelSize: Math.round(panel.fontSize * 1.4)
          font.bold: true
          bottomPadding: Style.spacing.lg
          leftPadding: Style.spacing.md
        }
        Repeater {
          model: panel.pages
          delegate: Rectangle {
            required property string modelData
            readonly property bool current: panel.page === modelData
            width: parent.width
            height: Math.round(panel.fontSize * 2.3)
            radius: Model.corner(Style.cornerRadius, 6)
            color: current ? Style.selectedAccentFill : navMouse.containsMouse ? Style.hoverFill : "transparent"
            Text {
              textFormat: Text.PlainText
              anchors.verticalCenter: parent.verticalCenter
              x: Style.spacing.md
              text: panel.t("settings.page." + modelData)
              color: parent.current ? Commons.Color.accent : panel.text
              font.pixelSize: panel.fontSize
              font.bold: parent.current
            }
            MouseArea {
              id: navMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: { panel.page = modelData; scroller.contentY = 0 }
            }
          }
        }
      }
    }

    Text {
      textFormat: Text.PlainText
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: panel.pad
      z: 2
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

    Flickable {
      id: scroller
      x: sidebar.width + panel.pad
      y: panel.pad
      width: card.width - sidebar.width - panel.pad * 2
      height: card.height - panel.pad * 2
      contentHeight: column.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds

      Column {
        id: column
        width: scroller.width - Style.spacing.lg
        spacing: Style.spacing.xxl

        Text {
          textFormat: Text.PlainText
          text: panel.t("settings.page." + panel.page)
          color: panel.text
          font.pixelSize: Math.round(panel.fontSize * 1.4)
          font.bold: true
        }

        // ---- appearance
        Page {
          name: "appearance"
          ChoiceRow {
            label: panel.t("settings.background")
            hint: panel.t("settings.backgroundHint")
            value: panel.config.background
            options: ["theme", "bar", "black", "accent", "none"]
            onPicked: function(v) { panel.dock.setOption("background", v) }
          }
          SliderRow {
            label: panel.t("settings.opacity")
            value: panel.config.opacity
            from: 0; to: 100; unit: "%"
            onMoved: function(v) { panel.dock.setOption("opacity", v) }
          }
          SwitchRow {
            label: panel.t("settings.blur")
            hint: panel.t("settings.blurHint")
            checked: panel.config.blur
            onToggled: panel.dock.setOption("blur", !panel.config.blur)
          }
          SwitchRow {
            visible: panel.config.background !== "none" && panel.config.opacity > 0
            label: panel.t("settings.shadow")
            checked: panel.config.shadow
            onToggled: panel.dock.setOption("shadow", !panel.config.shadow)
          }
          SwitchRow {
            label: panel.t("settings.border")
            checked: panel.config.border
            onToggled: panel.dock.setOption("border", !panel.config.border)
          }
          ChoiceRow {
            label: panel.t("settings.corners")
            hint: panel.t("settings.cornersHint")
            value: panel.config.corners
            options: ["theme", "rounded", "square"]
            onPicked: function(v) { panel.dock.setOption("corners", v) }
          }
          SliderRow {
            visible: panel.config.corners === "rounded"
            label: panel.t("settings.radius")
            value: panel.config.radius
            from: 0; to: 32; unit: " px"
            onMoved: function(v) { panel.dock.setOption("radius", v) }
          }
        }

        // ---- icons
        Page {
          name: "icons"
          SliderRow {
            label: panel.t("settings.iconSize")
            value: panel.config.iconSize
            from: 24; to: 64; unit: " px"
            onMoved: function(v) { panel.dock.setOption("iconSize", v) }
          }
          ChoiceRow {
            label: panel.t("settings.iconSet")
            hint: panel.t("settings.iconSetHint")
            value: panel.config.iconSet
            options: [""].concat(panel.dock.iconSets)
            optionText: function(v) {
              if (v === "") return panel.t("settings.iconSet.omarchy")
              var key = "settings.iconSet." + v
              var tr = panel.t(key)
              return tr !== key ? tr : v.charAt(0).toUpperCase() + v.slice(1)
            }
            onPicked: function(v) { panel.dock.setOption("iconSet", v) }
          }
          ChoiceRow {
            label: panel.t("settings.hover")
            value: panel.config.hover
            options: ["scale", "lift", "glow", "none"]
            onPicked: function(v) { panel.dock.setOption("hover", v) }
          }
          ChoiceRow {
            label: panel.t("settings.attention")
            hint: panel.t("settings.attentionHint")
            value: panel.config.attention
            options: ["bounce", "pulse", "off"]
            onPicked: function(v) { panel.dock.setOption("attention", v) }
          }
          SwitchRow {
            label: panel.t("settings.agentStatus")
            hint: panel.t("settings.agentStatusHint")
            checked: panel.config.agentStatus
            onToggled: panel.dock.setOption("agentStatus", !panel.config.agentStatus)
          }
          SwitchRow {
            label: panel.t("settings.agentIcons")
            hint: panel.t("settings.agentIconsHint")
            checked: panel.config.agentIcons
            onToggled: panel.dock.setOption("agentIcons", !panel.config.agentIcons)
          }
        }

        // ---- behaviour
        Page {
          name: "behavior"
          ChoiceRow {
            label: panel.t("settings.autohide")
            hint: panel.t("settings.autohideHint")
            value: panel.config.autohide
            options: ["off", "smart", "always"]
            onPicked: function(v) { panel.dock.setOption("autohide", v) }
          }
          ChoiceRow {
            label: panel.t("settings.menuButton")
            hint: panel.t("settings.menuButtonHint")
            value: panel.config.menuButton
            options: ["menu", "grid", "hidden"]
            onPicked: function(v) { panel.dock.setOption("menuButton", v) }
          }
          ChoiceRow {
            label: panel.t("settings.motion")
            hint: panel.t("settings.motionHint")
            value: panel.config.motion
            options: ["theme", "reduced", "off"]
            onPicked: function(v) { panel.dock.setOption("motion", v) }
          }
          SwitchRow {
            visible: panel.dock.omarchyDockVisibility !== ""
            label: panel.t("settings.omarchyDock")
            hint: panel.t("settings.omarchyDockHint")
            checked: panel.dock.omarchyDockVisibility !== "off"
            onToggled: panel.dock.setOmarchyDock(panel.dock.omarchyDockVisibility === "off")
          }
        }

        // ---- workspaces
        Page {
          name: "workspaces"
          SwitchRow {
            label: panel.t("settings.defaultSpaces")
            hint: panel.t("settings.defaultSpacesHint")
            checked: panel.config.defaultSpaces
            onToggled: panel.dock.setOption("defaultSpaces", !panel.config.defaultSpaces)
          }
          SwitchRow {
            label: panel.t("settings.collapse")
            hint: panel.t("settings.collapseHint")
            checked: panel.config.collapse
            onToggled: panel.dock.setOption("collapse", !panel.config.collapse)
          }
          SwitchRow {
            label: panel.t("settings.collapseSingle")
            hint: panel.t("settings.collapseSingleHint")
            checked: panel.config.collapseSingle
            onToggled: panel.dock.setOption("collapseSingle", !panel.config.collapseSingle)
          }
          SwitchRow {
            label: panel.t("settings.previews")
            hint: panel.t("settings.previewsHint")
            checked: panel.config.previews
            onToggled: panel.dock.setOption("previews", !panel.config.previews)
          }
          SwitchRow {
            label: panel.t("settings.layoutIcons")
            hint: panel.t("settings.layoutIconsHint")
            checked: panel.config.layoutIcons
            onToggled: panel.dock.setOption("layoutIcons", !panel.config.layoutIcons)
          }
        }

        // ---- shelf
        Page {
          name: "shelf"
          SwitchRow {
            label: panel.t("settings.shelf")
            hint: panel.t("settings.shelfHint")
            checked: panel.config.shelf
            onToggled: panel.dock.setOption("shelf", !panel.config.shelf)
          }
          SwitchRow {
            label: panel.t("settings.shelfCollapse")
            hint: panel.t("settings.shelfCollapseHint")
            checked: panel.config.shelfCollapse
            onToggled: panel.dock.setOption("shelfCollapse", !panel.config.shelfCollapse)
          }
        }

        // ---- extras
        Page {
          name: "extras"
          SwitchRow {
            primary: true
            label: panel.t("settings.trash")
            hint: panel.config.trash && panel.dock.trash.count < 0 ? panel.t("settings.trashUnavailable") : panel.t("settings.trashHint")
            checked: panel.config.trash
            onToggled: panel.dock.setOption("trash", !panel.config.trash)
          }
          SwitchRow {
            visible: panel.config.trash
            label: panel.t("settings.trashCount")
            checked: panel.config.trashCount
            onToggled: panel.dock.setOption("trashCount", !panel.config.trashCount)
          }
          Separator {}
          SwitchRow {
            primary: true
            label: panel.t("settings.tailnet")
            hint: panel.t("settings.tailnetHint")
            checked: panel.config.tailnet
            onToggled: panel.dock.setOption("tailnet", !panel.config.tailnet)
          }
          ExtraChoice {
            visible: panel.config.tailnet
            label: panel.t("settings.tailnetFold")
            value: panel.config.tailnetFold
            options: ["auto", "open", "folded"]
            onPicked: function(v) { panel.dock.setOption("tailnetFold", v) }
          }
          Separator {}
          SwitchRow {
            primary: true
            label: panel.t("settings.drives")
            hint: panel.t("settings.drivesHint")
            checked: panel.config.drives
            onToggled: panel.dock.setOption("drives", !panel.config.drives)
          }
          Repeater {
            model: panel.config.drives ? [
              { key: "sort", options: Model.FOLDER_SORTS },
              { key: "display", options: Model.FOLDER_DISPLAYS },
              { key: "view", options: Model.FOLDER_VIEWS }
            ] : []
            delegate: ExtraChoice {
              required property var modelData
              label: panel.t("settings.drive." + modelData.key)
              value: panel.config.driveFolder[modelData.key]
              options: modelData.options
              prefix: "folder." + modelData.key + "."
              onPicked: function(v) { panel.dock.setDriveOption(modelData.key, v) }
            }
          }
        }

        // ---- folders
        Page {
          name: "folders"
          Repeater {
            model: panel.config.folders
            delegate: Item {
              required property var modelData
              required property int index
              width: column.width
              height: Math.round(panel.fontSize * 2)
              Image {
                id: folderIcon
                anchors.verticalCenter: parent.verticalCenter
                width: parent.height
                height: parent.height
                sourceSize.width: width * 2
                sourceSize.height: height * 2
                fillMode: Image.PreserveAspectFit
                source: panel.dock.folderIconSource(modelData.icon)
              }
              Row {
                anchors.left: folderIcon.right
                anchors.leftMargin: Style.spacing.lg
                anchors.right: removeButton.left
                anchors.rightMargin: Style.spacing.md
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.spacing.md
                Text {
                  id: folderName
                  textFormat: Text.PlainText
                  text: modelData.name
                  width: Math.min(implicitWidth, parent.width * 0.45)
                  elide: Text.ElideRight
                  color: panel.text
                  font.pixelSize: panel.fontSize
                }
                Text {
                  textFormat: Text.PlainText
                  text: modelData.path
                  width: Math.max(0, parent.width - folderName.width - parent.spacing)
                  elide: Text.ElideMiddle
                  color: panel.muted
                  font.pixelSize: panel.fontSize
                }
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
              onCommitted: function(text) { if (panel.dock.addFolder(text)) newFolder.clear() }
            }
            Button {
              id: addButton
              label: panel.t("settings.folderAdd")
              onClicked: { if (panel.dock.addFolder(newFolder.current)) newFolder.clear() }
            }
          }
        }

        // ---- about
        Page {
          name: "about"
          Row {
            spacing: Style.spacing.md
            Text {
              textFormat: Text.PlainText
              text: "Spacedock"
              color: panel.text
              font.pixelSize: panel.fontSize
              font.bold: true
            }
            Text {
              textFormat: Text.PlainText
              text: panel.t("settings.version", panel.dock.version)
              color: panel.muted
              font.pixelSize: panel.fontSize
            }
          }
          Hint { text: panel.t("settings.aboutText") }
          Hint { text: panel.t("settings.license") }
          Text {
            textFormat: Text.PlainText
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
  }

  // ---- building blocks

  // One settings page: shown while it is the one picked.
  component Page: Column {
    property string name
    visible: panel.page === name
    width: column.width
    spacing: Style.spacing.xxl
  }

  component Separator: Rectangle {
    width: column.width
    height: 1
    color: Util.alpha(panel.text, 0.12)
  }

  component ExtraChoice: Row {
    id: choice
    required property string label
    required property string value
    required property var options
    property string prefix: "settings.option."
    signal picked(string value)
    width: column.width
    spacing: Style.spacing.sm
    Text {
      id: optionLabel
      textFormat: Text.PlainText
      text: choice.label
      width: Math.max(implicitWidth, Math.round(panel.fontSize * 7.5))
      height: Math.round(panel.fontSize * 2)
      verticalAlignment: Text.AlignVCenter
      color: panel.text
      font.pixelSize: panel.fontSize
    }
    Flow {
      width: choice.width - optionLabel.width - choice.spacing
      spacing: choice.spacing
      Repeater {
        model: choice.options
        delegate: Button {
          required property string modelData
          compact: true
          label: panel.t(choice.prefix + modelData)
          selected: choice.value === modelData
          onClicked: choice.picked(modelData)
        }
      }
    }
  }

  // A title, a hint at full width, then the options as buttons from the left.
  component ChoiceRow: Column {
    id: choice
    property string label
    property string hint
    property var value
    property var options: []
    property var optionText: null
    signal picked(var value)
    width: column.width
    spacing: Style.spacing.sm
    Text { textFormat: Text.PlainText; text: choice.label; color: panel.text; font.pixelSize: panel.fontSize }
    Hint { visible: choice.hint !== ""; text: choice.hint }
    Flow {
      width: parent.width
      spacing: Style.spacing.sm
      topPadding: Style.spacing.xs
      Repeater {
        model: choice.options
        delegate: Button {
          required property var modelData
          label: choice.optionText ? choice.optionText(modelData) : panel.t("settings.option." + modelData)
          selected: choice.value === modelData
          onClicked: choice.picked(modelData)
        }
      }
    }
  }

  // A title and its value, a track below; the file is written on release.
  component SliderRow: Column {
    id: slider
    property string label
    property real value
    property real from: 0
    property real to: 100
    property string unit: ""
    property real live: value
    property bool dragging: false
    signal moved(real value)
    onValueChanged: if (!dragging) live = value
    width: column.width
    spacing: Style.spacing.sm
    Item {
      width: parent.width
      height: sliderTitle.implicitHeight
      Text { textFormat: Text.PlainText; id: sliderTitle; text: slider.label; color: panel.text; font.pixelSize: panel.fontSize }
      Text {
        textFormat: Text.PlainText
        anchors.right: parent.right
        text: Math.round(slider.live) + slider.unit
        color: panel.muted
        font.pixelSize: panel.fontSize
      }
    }
    Item {
      width: parent.width
      height: Math.round(panel.fontSize * 1.4)
      Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: 4
        radius: Style.cornerRadius > 0 ? 2 : 0
        color: Util.alpha(panel.text, 0.15)
        Rectangle {
          width: parent.width * (slider.live - slider.from) / (slider.to - slider.from)
          height: parent.height
          radius: Style.cornerRadius > 0 ? 2 : 0
          color: Commons.Color.accent
        }
      }
      Rectangle {
        width: Math.round(panel.fontSize * 1.1)
        height: width
        radius: Style.cornerRadius > 0 ? width / 2 : 0
        anchors.verticalCenter: parent.verticalCenter
        x: (parent.width - width) * (slider.live - slider.from) / (slider.to - slider.from)
        color: Commons.Color.accent
        border.width: 2
        border.color: Commons.Color.popups.background
      }
      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        function at(x) {
          var f = Math.max(0, Math.min(1, x / width))
          return Math.round(slider.from + f * (slider.to - slider.from))
        }
        onPressed: function(e) { slider.dragging = true; slider.live = at(e.x) }
        onPositionChanged: function(e) { if (pressed) slider.live = at(e.x) }
        onReleased: { slider.dragging = false; if (slider.live !== slider.value) slider.moved(slider.live) }
        onCanceled: { slider.dragging = false; slider.live = slider.value }
      }
    }
  }

  component Hint: Text {
    textFormat: Text.PlainText
    width: column.width
    visible: text !== ""
    wrapMode: Text.WordWrap
    color: panel.muted
    font.pixelSize: Math.round(panel.fontSize * 0.9)
  }

  component SwitchRow: Item {
    id: row
    property string label
    property string hint
    property bool checked
    property bool primary: false
    signal toggled()
    width: column.width
    height: Math.max(knobTrack.height, texts.implicitHeight)
    Column {
      id: texts
      width: parent.width - knobTrack.width - Style.spacing.xl
      spacing: Style.spacing.xxs
      Text { textFormat: Text.PlainText; text: row.label; color: panel.text; font.pixelSize: panel.fontSize; font.bold: row.primary }
      Hint { width: texts.width; text: row.hint }
    }
    Rectangle {
      id: knobTrack
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: Math.round(panel.fontSize * 2.6)
      height: Math.round(panel.fontSize * 1.4)
      radius: Style.cornerRadius > 0 ? height / 2 : 0
      color: row.checked ? Commons.Color.accent : Util.alpha(panel.text, 0.2)
      Behavior on color { ColorAnimation { duration: panel.dock.duration(150) } }
      Rectangle {
        width: parent.height - 4
        height: width
        radius: Style.cornerRadius > 0 ? width / 2 : 0
        y: 2
        x: row.checked ? parent.width - width - 2 : 2
        color: Commons.Color.popups.background
        Behavior on x { NumberAnimation { duration: panel.dock.duration(150); easing.type: Easing.OutCubic } }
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
    radius: Model.corner(Style.cornerRadius, 6)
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
        textFormat: Text.PlainText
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
    property bool selected: false
    property bool compact: false
    signal clicked()
    width: buttonText.implicitWidth + (compact ? Style.spacing.sm : Style.spacing.xl) * 2
    height: Math.round(panel.fontSize * 2)
    radius: Model.corner(Style.cornerRadius, 6)
    color: button.selected ? Style.selectedAccentFill : buttonMouse.containsMouse ? Style.hoverFill : Util.alpha(panel.text, 0.06)
    border.width: 1
    border.color: button.selected ? Commons.Color.accent : Util.alpha(panel.text, 0.15)
    Text {
      id: buttonText
      textFormat: Text.PlainText
      anchors.centerIn: parent
      text: button.label
      color: button.selected ? Commons.Color.accent : panel.text
      font.pixelSize: button.compact ? Math.round(panel.fontSize * 0.9) : panel.fontSize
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
