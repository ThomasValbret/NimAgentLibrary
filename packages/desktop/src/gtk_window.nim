## GTK 3 and WebKitGTK 4.1 via the operating system. All calls run on the GUI thread.
const
  Gtk = "libgtk-3.so.0"
  WebKit = "libwebkit2gtk-4.1.so.0"
  GObject = "libgobject-2.0.so.0"
  Glib = "libglib-2.0.so.0"
  Accept = -3.cint
  Cancel = -6.cint

{.push importc, cdecl, dynlib: Gtk.}
proc gtk_init_check(argc, argv: pointer): cint
proc gtk_window_new(kind: cint): pointer
proc gtk_window_set_title(win: pointer, name: cstring)
proc gtk_window_set_default_size(win: pointer, width, height: cint)
proc gtk_window_set_position(win: pointer, position: cint)
proc gtk_widget_show_all(widget: pointer)
proc gtk_widget_destroy(widget: pointer)
proc gtk_main_iteration_do(wait: cint): cint
proc gtk_events_pending(): cint
proc gtk_container_add(widget, child: pointer)
proc gtk_container_set_border_width(widget: pointer, width: cuint)
proc gtk_file_chooser_dialog_new(title: cstring, parent: pointer, action: cint, button: cstring): pointer {.varargs.}
proc gtk_file_chooser_get_filename(widget: pointer): cstring
proc gtk_file_filter_new(): pointer
proc gtk_file_filter_add_pattern(filter: pointer, pattern: cstring)
proc gtk_file_filter_set_name(filter: pointer, name: cstring)
proc gtk_file_chooser_add_filter(widget, filter: pointer)
proc gtk_dialog_run(widget: pointer): cint
proc gtk_message_dialog_new(parent: pointer, flags, kind, buttons: cint, fmt: cstring): pointer {.varargs.}
proc gtk_dialog_new(): pointer
proc gtk_dialog_add_button(dialog: pointer, label: cstring, response: cint): pointer
proc gtk_dialog_get_content_area(dialog: pointer): pointer
proc gtk_dialog_set_default_response(dialog: pointer, response: cint)
proc gtk_label_new(text: cstring): pointer
proc gtk_box_set_spacing(box: pointer, spacing: cint)
proc gtk_entry_new(): pointer
proc gtk_entry_set_visibility(entry: pointer, visible: cint)
proc gtk_entry_set_max_length(entry: pointer, length: cint)
proc gtk_entry_set_activates_default(entry: pointer, active: cint)
proc gtk_entry_get_text(entry: pointer): cstring
proc gtk_entry_set_text(entry: pointer, text: cstring)
{.pop.}

{.push importc, cdecl, dynlib: WebKit.}
proc webkit_web_context_new_ephemeral(): pointer
proc webkit_web_view_new_with_context(ctx: pointer): pointer
proc webkit_web_view_load_uri(view: pointer, url: cstring)
proc webkit_web_view_get_uri(view: pointer): cstring
proc webkit_web_view_evaluate_javascript(view: pointer, script: cstring, length: int, world, source, cancel, callback, user: pointer)
proc webkit_navigation_policy_decision_get_navigation_action(decision: pointer): pointer
proc webkit_navigation_action_get_request(action: pointer): pointer
proc webkit_uri_request_get_uri(request: pointer): cstring
proc webkit_policy_decision_ignore(decision: pointer)
{.pop.}
proc g_free(value: pointer) {.importc, cdecl, dynlib: Glib.}
proc g_object_unref(value: pointer) {.importc, cdecl, dynlib: GObject.}
proc g_signal_connect_data(widget: pointer, name: cstring, callback, data, destroy: pointer,
                           flags: cint): culong {.importc, cdecl, dynlib: GObject.}

var running: bool
var allowed, login: string
proc signal(widget: pointer, name: cstring, callback: pointer) =
  discard g_signal_connect_data(widget, name, callback, nil, nil, 0)
proc closed(widget, data: pointer) {.cdecl.} = running = false
proc navigation(view, decision: pointer, kind: cint, data: pointer): cint {.cdecl.} =
  if kind == 2: return 0 # response
  if kind == 0:
    let action = webkit_navigation_policy_decision_get_navigation_action(decision)
    let target = webkit_uri_request_get_uri(webkit_navigation_action_get_request(action))
    if target != nil and $target == allowed: return 0
  webkit_policy_decision_ignore(decision)
  return 1
proc loaded(view: pointer, event: cint, data: pointer) {.cdecl.} =
  if event == 3 and $webkit_web_view_get_uri(view) == allowed and login.len > 0:
    webkit_web_view_evaluate_javascript(view, login.cstring, -1, nil, nil, nil, nil, nil)
    login.setLen(0)

proc init*() =
  if gtk_init_check(nil,nil) == 0: quit("NimAgent Desktop requires a graphical display.", 1)
proc alert*(message: string) =
  let d = gtk_message_dialog_new(nil, 1, 3, 1, "%s", message.cstring)
  discard gtk_dialog_run(d)
  gtk_widget_destroy(d)

proc selectFile*(): string =
  let d = gtk_file_chooser_dialog_new("NimAgent · Ouvrir une flotte de confiance", nil, 0,
    "Annuler", Cancel, "Ouvrir", Accept, nil)
  defer: gtk_widget_destroy(d)
  let filter = gtk_file_filter_new()
  gtk_file_filter_add_pattern(filter, "*.json")
  gtk_file_filter_set_name(filter, "Flotte NimAgent (*.json)")
  gtk_file_chooser_add_filter(d, filter)
  if gtk_dialog_run(d) == Accept:
    let path = gtk_file_chooser_get_filename(d)
    if path != nil:
      result = $path
      g_free(path)

proc password*(label: string): string =
  let d = gtk_dialog_new()
  defer: gtk_widget_destroy(d)
  gtk_window_set_title(d, "NimAgent · Connexion")
  gtk_window_set_default_size(d, 435, -1)
  let box = gtk_dialog_get_content_area(d)
  gtk_container_set_border_width(box, 20)
  gtk_box_set_spacing(box, 12)
  gtk_container_add(box, gtk_label_new(label.cstring))
  let entry = gtk_entry_new()
  gtk_entry_set_visibility(entry, 0)
  gtk_entry_set_max_length(entry, 257)
  gtk_entry_set_activates_default(entry, 1)
  gtk_container_add(box, entry)
  discard gtk_dialog_add_button(d, "Annuler", Cancel)
  discard gtk_dialog_add_button(d, "Continuer", Accept)
  gtk_dialog_set_default_response(d, Accept)
  gtk_widget_show_all(d)
  if gtk_dialog_run(d) == Accept: result = $gtk_entry_get_text(entry)
  gtk_entry_set_text(entry, "")

proc openView*(url, script: string) =
  allowed = url
  login = script
  let win = gtk_window_new(0)
  gtk_window_set_title(win, "NimAgent · Console distante")
  gtk_window_set_default_size(win, 1160, 780)
  gtk_window_set_position(win, 1)
  let context = webkit_web_context_new_ephemeral()
  let view = webkit_web_view_new_with_context(context)
  g_object_unref(context)
  gtk_container_add(win,view)
  signal(win,"destroy",cast[pointer](closed))
  signal(view,"decide-policy",cast[pointer](navigation))
  signal(view,"load-changed",cast[pointer](loaded))
  running = true
  gtk_widget_show_all(win)
  webkit_web_view_load_uri(view,url.cstring)

proc processEvents*(): bool =
  for i in 0..<32:
    if gtk_events_pending() == 0: break
    discard gtk_main_iteration_do(0)
  running
