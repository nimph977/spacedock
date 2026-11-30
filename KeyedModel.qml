import QtQuick

// A list model of keys that a Repeater can follow without rebuilding its
// delegates: sync() moves, inserts and removes rows to match the keys, so a
// section or an icon keeps its state (and its animation) when the list
// around it changes.
ListModel {
  id: model

  function sync(keys) {
    for (var i = 0; i < keys.length; i++) {
      if (i < model.count && model.get(i).key === keys[i]) continue
      var found = -1
      for (var j = i + 1; j < model.count; j++) if (model.get(j).key === keys[i]) { found = j; break }
      if (found >= 0) model.move(found, i, 1)
      else model.insert(i, { key: keys[i] })
    }
    if (model.count > keys.length) model.remove(keys.length, model.count - keys.length)
  }
}
