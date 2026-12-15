// AppGrid and AppLibrary may live in a custom Omarchy installation. Load
// their sibling search helper once, on the first search after a local edit.
function search(libraryPath, library, edits, query) {
  if (typeof sortedEntries !== "function")
    Qt.include("file://" + libraryPath.replace(/AppLibrary\.qml$/, "AppSearch.js"))
  if (typeof sortedEntries !== "function") return library.sortedEntries(query)

  if (!library.isHiddenEntry) {
    // The shell's restricted menu API exposes only already-filtered rows.
    const visible = library.sortedEntries("").map(function(row) { return row.entry })
    return sortedEntries(visible.map(function(entry) {
      return entry.id in edits ? edits[entry.id] : entry
    }), query)
  }
  const entries = DesktopEntries.applications.values.filter(function(entry) {
    return entry && !(entry.id in edits)
  })
  for (const id in edits) if (edits[id]) entries.push(edits[id])
  return sortedEntries(entries, query, function(entry) { return library.isHiddenEntry(entry) })
}
