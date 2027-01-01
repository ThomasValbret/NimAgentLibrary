## Native widgets for the local GUI. No browser, network service or background thread.
import ../utils/platform

type
  Field* = enum
    heading, conversation, prompt, send, setting, value, choice, apply,
    provider, model, change, activity, status,
    chatTab, statsTab, contextTab, traceTab, commandTab, sessionTab, terminalTab,
    backPage, nextPage, skillFolder, saveCopy, loadCopy, setKey, password
  Action* = enum
    idle, submit, updateSetting, updateModel, inspect, selectSetting, selectProvider, closeWindow,
    showChat, showStats, showContext, showTrace, showCommands, showSession, showTerminal,
    goBack, goNext, pickSkills, saveSession, loadSession, updateKey

const labels* = ["Conversation", "Télémétrie", "Contexte", "Traces", "Commandes", "Session", "Terminal",
                 "Précédent", "Suivant", "Dossier de skills…", "Sauvegarder…", "Charger…", "Appliquer la clé"]

when NimAgentPlatformLinux:
  const Gtk = "libgtk-3.so.0"
  {.push importc, cdecl, dynlib: Gtk.}
  proc gtk_init_check(argc,argv: pointer): cint
  proc gtk_window_new(kind: cint): pointer
  proc gtk_window_set_title(win: pointer, name: cstring)
  proc gtk_window_set_default_size(win: pointer, width, height: cint)
  proc gtk_box_new(orientation, spacing: cint): pointer
  proc gtk_box_pack_start(box, child: pointer, expand, fill: cint, pad: cuint)
  proc gtk_container_set_border_width(box: pointer, width: cuint)
  proc gtk_container_add(widget,child: pointer)
  proc gtk_combo_box_text_new(): pointer
  proc gtk_combo_box_text_append_text(combo: pointer, text: cstring)
  proc gtk_combo_box_text_remove_all(combo: pointer)
  proc gtk_combo_box_set_active(combo: pointer, index: cint)
  proc gtk_combo_box_get_active(combo: pointer): cint
  proc gtk_button_new_with_label(text: cstring): pointer
  proc gtk_button_set_label(button: pointer, text: cstring)
  proc gtk_label_new(text: cstring): pointer
  proc gtk_label_set_text(label: pointer, text: cstring)
  proc gtk_label_set_xalign(label: pointer, align: cfloat)
  proc gtk_label_set_ellipsize(label: pointer, mode: cint)
  proc gtk_entry_set_visibility(entry: pointer, visible: cint)
  proc gtk_entry_set_input_purpose(entry: pointer, purpose: cint)
  proc gtk_file_chooser_dialog_new(title: cstring, parent: pointer, action: cint,
      first: cstring, cancel: cint, second: cstring, accept: cint, last: pointer): pointer {.varargs.}
  proc gtk_dialog_run(dialog: pointer): cint
  proc gtk_file_chooser_get_filename(dialog: pointer): cstring
  proc gtk_entry_new(): pointer
  proc gtk_entry_get_text(entry: pointer): cstring
  proc gtk_entry_set_text(entry: pointer, text: cstring)
  proc gtk_entry_set_placeholder_text(entry: pointer, text: cstring)
  proc gtk_text_view_new(): pointer
  proc gtk_text_view_set_editable(view: pointer, flag: cint)
  proc gtk_text_view_set_cursor_visible(view: pointer, flag: cint)
  proc gtk_text_view_set_wrap_mode(view: pointer, mode: cint)
  proc gtk_text_view_set_left_margin(view: pointer, size: cint)
  proc gtk_text_view_set_right_margin(view: pointer, size: cint)
  proc gtk_text_view_set_top_margin(view: pointer, size: cint)
  proc gtk_text_view_set_bottom_margin(view: pointer, size: cint)
  proc gtk_text_view_set_pixels_above_lines(view: pointer, size: cint)
  proc gtk_text_view_get_buffer(view: pointer): pointer
  proc gtk_text_buffer_set_text(buffer: pointer, text: cstring, length: cint)
  proc gtk_text_buffer_get_start_iter(buffer, iter: pointer)
  proc gtk_text_buffer_place_cursor(buffer, iter: pointer)
  proc gtk_text_buffer_get_insert(buffer: pointer): pointer
  proc gtk_text_view_scroll_mark_onscreen(view, mark: pointer)
  proc gtk_scrolled_window_new(h,v: pointer): pointer
  proc gtk_widget_set_visible(widget: pointer, flag: cint)
  proc gtk_widget_set_sensitive(widget: pointer, flag: cint)
  proc gtk_widget_get_style_context(widget: pointer): pointer
  proc gtk_style_context_add_class(context: pointer, name: cstring)
  proc gtk_widget_show_all(widget: pointer)
  proc gtk_widget_destroy(widget: pointer)
  proc gtk_widget_grab_focus(widget: pointer)
  proc gtk_main_iteration_do(wait: cint): cint
  proc gtk_events_pending(): cint
  {.pop.}
  proc g_free(data: pointer) {.importc, cdecl, dynlib: "libglib-2.0.so.0".}
  proc g_signal_connect_data(widget: pointer, name: cstring, callback, data, destroy: pointer,
                             flags: cint): culong {.importc, cdecl, dynlib: "libgobject-2.0.so.0".}
  type Window* = ref object
    root: pointer
    widgets: array[Field,pointer]
    changing: bool
    next: Action

  proc clicked(widget, data: pointer) {.cdecl.} =
    let w = cast[Window](data)
    if w.changing or w.next != idle: return
    for field in Field:
      if w.widgets[field] == widget:
        w.next = case field
          of prompt,send: submit
          of password: updateKey
          of apply: updateSetting
          of change: updateModel
          of activity: inspect
          of setting: selectSetting
          of provider: selectProvider
          of chatTab..setKey: Action(ord(showChat) + ord(field) - ord(chatTab))
          else: idle
        return

  proc closed(widget, event, data: pointer): cint {.cdecl.} =
    cast[Window](data).next = closeWindow
    return 1 # wait for the pending turn before disposing the widgets

  proc openWindow*(title: string): Window =
    if gtk_init_check(nil,nil) == 0: raise newException(IOError, "No graphical display available")
    let w = Window(root: gtk_window_new(0))
    gtk_window_set_default_size(w.root, 860, 620)
    gtk_window_set_title(w.root,title.cstring)
    let main = gtk_box_new(1,12)
    gtk_container_set_border_width(main,18)
    gtk_container_add(w.root,main)
    let top = gtk_box_new(0,8)
    let tabs = gtk_box_new(0,5)
    let actions = gtk_box_new(0,8)
    let secret = gtk_box_new(0,8)
    let chat = gtk_scrolled_window_new(nil,nil)
    let input = gtk_box_new(0,8)
    let settings = gtk_box_new(0,8)
    let inference = gtk_box_new(0,8)
    for row in [top,tabs,chat,actions,input,settings,inference,secret]:
      gtk_box_pack_start(main,row,cint(row == chat),1,0)
    for field in Field:
      let widget = case field
        of heading,status: gtk_label_new("")
        of conversation: gtk_text_view_new()
        of prompt,value,model,password: gtk_entry_new()
        of setting,choice,provider: gtk_combo_box_text_new()
        of send: gtk_button_new_with_label("Envoyer")
        of apply: gtk_button_new_with_label("Appliquer")
        of change: gtk_button_new_with_label("Changer de modèle")
        of activity: gtk_button_new_with_label("Activité")
        of chatTab..setKey: gtk_button_new_with_label(labels[ord(field)-ord(chatTab)].cstring)
      w.widgets[field] = widget
      if field in {heading,status}:
        gtk_label_set_xalign(widget,0)
        gtk_label_set_ellipsize(widget,3)
      if field == conversation:
        gtk_container_add(chat,widget)
        gtk_text_view_set_editable(widget,0)
        gtk_text_view_set_cursor_visible(widget,0)
        gtk_text_view_set_wrap_mode(widget,3)
        gtk_text_view_set_left_margin(widget,18)
        gtk_text_view_set_right_margin(widget,18)
        gtk_text_view_set_top_margin(widget,12)
        gtk_text_view_set_bottom_margin(widget,12)
        gtk_text_view_set_pixels_above_lines(widget,5)
      else:
        let row = case field
          of heading, activity: top
          of prompt, send: input
          of setting, value, choice, apply: settings
          of provider, model, change: inference
          of chatTab..terminalTab: tabs
          of backPage..loadCopy: actions
          of password, setKey: secret
          else: main
        gtk_box_pack_start(row,widget,cint(field notin {send,apply,change,activity,status,setKey}),1,0)
      let signal = case field
        of send,apply,change,activity,chatTab..setKey: "clicked"
        of setting, provider: "changed"
        of prompt,password: "activate"
        else: ""
      if signal.len > 0:
        discard g_signal_connect_data(widget,signal.cstring,cast[pointer](clicked),cast[pointer](w),nil,0)
    gtk_style_context_add_class(gtk_widget_get_style_context(w.widgets[send]),"suggested-action")
    gtk_entry_set_visibility(w.widgets[password],0)
    gtk_entry_set_input_purpose(w.widgets[password],8)
    gtk_entry_set_placeholder_text(w.widgets[password],"Clé API du fournisseur actif · mémoire seulement")
    gtk_entry_set_placeholder_text(w.widgets[prompt],"Écrivez votre message puis appuyez sur Entrée")
    gtk_entry_set_placeholder_text(w.widgets[model],"Identifiant du modèle")
    discard g_signal_connect_data(w.root,"delete-event",cast[pointer](closed),cast[pointer](w),nil,0)
    gtk_widget_show_all(w.root)
    gtk_widget_grab_focus(w.widgets[prompt])
    w

  proc set*(w: Window, field: Field, text: string) =
    let handle = w.widgets[field]
    case field
    of heading,status: gtk_label_set_text(handle,text.cstring)
    of conversation:
      let buffer = gtk_text_view_get_buffer(handle)
      gtk_text_buffer_set_text(buffer,text.cstring,-1)
      gtk_text_view_scroll_mark_onscreen(handle,gtk_text_buffer_get_insert(buffer))
    of prompt,value,model,password: gtk_entry_set_text(handle,text.cstring)
    of send,apply,change,activity,chatTab..setKey: gtk_button_set_label(handle,text.cstring)
    else: discard

  proc scrollStart*(w: Window) =
    let widget = w.widgets[conversation]
    let buffer = gtk_text_view_get_buffer(widget)
    # GtkTextIter is an opaque stack value (14 fields with pointer alignment).
    var iter: array[16, pointer]
    gtk_text_buffer_get_start_iter(buffer,addr iter)
    gtk_text_buffer_place_cursor(buffer,addr iter)
    gtk_text_view_scroll_mark_onscreen(widget,gtk_text_buffer_get_insert(buffer))

  proc chooseFolder*(w: Window, title: string): string =
    let dialog = gtk_file_chooser_dialog_new(title.cstring,w.root,2,"Annuler",-6,"Choisir",-3,nil)
    if dialog == nil: return
    defer: gtk_widget_destroy(dialog)
    if gtk_dialog_run(dialog) == -3:
      let path = gtk_file_chooser_get_filename(dialog)
      if path != nil:
        result = $path
        g_free(path)

  proc read*(w: Window, field: Field): string = $gtk_entry_get_text(w.widgets[field])
  proc focus*(w: Window) = gtk_widget_grab_focus(w.widgets[prompt])
  proc focusPassword*(w: Window) = gtk_widget_grab_focus(w.widgets[password])
  proc visible*(w: Window, field: Field, flag: bool) = gtk_widget_set_visible(w.widgets[field],cint(flag))
  proc enabled*(w: Window, field: Field, flag: bool) = gtk_widget_set_sensitive(w.widgets[field],cint(flag))
  proc index*(w: Window, field: Field): int = int(gtk_combo_box_get_active(w.widgets[field]))
  proc items*(w: Window, field: Field, values: seq[string], selected: int) =
    w.changing = true
    defer: w.changing = false
    let widget = w.widgets[field]
    gtk_combo_box_text_remove_all(widget)
    for item in values: gtk_combo_box_text_append_text(widget,item.cstring)
    gtk_combo_box_set_active(widget,selected.cint)

  proc step*(w: Window): Action =
    for i in 0..<32:
      if w.next != idle or gtk_events_pending() == 0: break
      discard gtk_main_iteration_do(0)
    result = w.next
    w.next = idle
  proc dispose*(w: Window) =
    w.changing = true
    gtk_widget_destroy(w.root)
elif NimAgentPlatformWindows:
  import std/strutils
  {.compile: "gui_win32.c".}
  {.passL: "-luser32 -lgdi32 -lshell32 -lole32".}
  type Window* = distinct pointer
  proc make(title: WideCString): pointer {.cdecl,importc: "nag_open".}
  proc write(w: Window, id: cint, text: WideCString) {.cdecl,importc: "nag_set".}
  proc fetch(w: Window, id: cint, text: WideCString, size: cint): cint {.cdecl,importc: "nag_get".}
  proc show(w: Window, id, flag: cint) {.cdecl,importc: "nag_show".}
  proc enable(w: Window, id, flag: cint) {.cdecl,importc: "nag_enable".}
  proc select(w: Window, id, pos: cint): cint {.cdecl,importc: "nag_select".}
  proc add(w: Window, id: cint, value: WideCString) {.cdecl,importc: "nag_add".}
  proc folder(w: Window, title, data: WideCString): cint {.cdecl,importc: "nag_folder".}
  proc chooseFolder*(w: Window, title: string): string =
    let data = newWideCString(32768)
    if w.folder(newWideCString(title),data) != 0: result = $data
  proc pump(w: Window): cint {.cdecl,importc: "nag_step".}
  proc dispose*(w: Window) {.cdecl,importc: "nag_close".}
  proc focus*(w: Window) {.cdecl,importc: "nag_focus".}
  proc scrollStart*(w: Window) {.cdecl,importc: "nag_scroll_start".}
  proc focusPassword*(w: Window) {.cdecl,importc: "nag_focus_password".}
  proc openWindow*(title: string): Window =
    let ptrWin = make(newWideCString(title))
    if ptrWin == nil: raise newException(IOError,"Cannot open the local window")
    result = Window(ptrWin)
    for field in chatTab..setKey:
      write(result, cint(field), newWideCString(labels[ord(field)-ord(chatTab)]))
  proc set*(w: Window, field: Field, text: string) =
    write(w,cint(field),newWideCString(text.replace("\n","\r\n")))
  proc read*(w: Window, field: Field): string =
    let data = newWideCString(65537)
    if fetch(w, cint(field),data,65537) < 0: raise newException(ValueError,"Input too long")
    result = $data
    if field == password: zeroMem(cast[pointer](WideCString(data)),65537 * 2)
  proc visible*(w: Window, field: Field, flag: bool) = show(w,cint(field),cint(flag))
  proc enabled*(w: Window, field: Field, flag: bool) = enable(w,cint(field),cint(flag))
  proc index*(w: Window, field: Field): int = int(select(w,cint(field),-2))
  proc items*(w: Window, field: Field, values: seq[string], selected: int) =
    discard select(w,cint(field),-1)
    for entry in values: add(w,cint(field),newWideCString(entry))
    if selected >= 0: discard select(w,cint(field),selected.cint)
  proc step*(w: Window): Action = Action(pump(w))
else:
  {.error: "gui() supports Linux and Windows.".}
