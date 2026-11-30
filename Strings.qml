import QtQuick
import Quickshell.Io
import qs.Commons as Commons

// The dock's own strings, in the language Omarchy is set to: i18n/<code>.json
// over i18n/en.json, so a missing translation falls back to English per
// string. t(key, a1, a2) fills %1 and %2.
QtObject {
  id: strings

  readonly property string language: Commons.I18n.language || "en"
  readonly property var english: parse(englishFile.text())
  readonly property var local: strings.language === "en" ? ({}) : parse(localFile.text())

  function parse(raw) {
    try { return JSON.parse(raw || "{}") || {} } catch (e) { return {} }
  }

  function t(key, a1, a2) {
    var s = strings.local[key] || strings.english[key] || key
    if (a1 !== undefined) s = s.split("%1").join(String(a1))
    if (a2 !== undefined) s = s.split("%2").join(String(a2))
    return s
  }

  property FileView englishFile: FileView {
    path: Qt.resolvedUrl("i18n/en.json").toString().replace(/^file:\/\//, "")
    blockLoading: true
  }
  property FileView localFile: FileView {
    path: strings.language === "en" ? "" : Qt.resolvedUrl("i18n/" + strings.language + ".json").toString().replace(/^file:\/\//, "")
    blockLoading: true
    printErrors: false
  }
}
