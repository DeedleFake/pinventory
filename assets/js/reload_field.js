// LiveView never patches the text of a focused field. When the server reloads
// a field the user left unedited, take the new value unless they have typed
// since the server last saw it.
export default function reloadField(doc, {id, from, to}) {
  const field = doc.getElementById(id)
  if (field && field.value === from) field.value = to
}
