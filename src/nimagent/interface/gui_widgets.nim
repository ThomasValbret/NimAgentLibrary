## Native widgets for the local GUI. No browser, network service or background thread.
import ../utils/platform
import ../cli/terminal_style
import ./identity
import std/strutils

type Highlight* = enum hlTitle, hlVoice, hlDetail, hlSuccess, hlWarning

from ./window_port import Field, Action
export Field, Action

const labels* = ["Conversation", "Télémétrie", "Contexte", "Traces", "Commandes", "Session", "Terminal",
                 "Précédent", "Suivant", "Dossier de skills…", "Sauvegarder…", "Charger…", "Appliquer la clé"]

when NimAgentPlatformLinux:
  const Gtk = "libgtk-3.so.0"
  {.push importc, cdecl, dynlib: Gtk.}
  proc gtk_init_check(argc,argv: pointer): cint
  proc gtk_css_provider_new(): pointer
  proc gtk_css_provider_load_from_data(provider: pointer, css: cstring, length: int, error: pointer): cint
  proc gtk_style_context_add_provider_for_screen(screen, provider: pointer, priority: cuint)
  proc gtk_style_context_remove_provider_for_screen(screen, provider: pointer)
  proc gtk_style_context_remove_class(context: pointer, name: cstring)
  proc gtk_widget_get_screen(widget:pointer): pointer
  proc gtk_widget_set_name(widget:pointer, name: cstring)
  proc gtk_widget_set_tooltip_text(widget:pointer, text: cstring)
  proc gtk_widget_set_margin_start(widget:pointer, value:cint)
  proc gtk_widget_set_margin_end(widget:pointer, value:cint)
  proc gtk_widget_set_valign(widget:pointer, align:cint)
  proc gtk_box_pack_end(box, child:pointer, expand, fill:cint, pad:cuint)
  proc gtk_image_new_from_pixbuf(pixbuf:pointer):pointer
  proc gtk_window_set_icon(window,icon:pointer)
  proc gtk_button_set_image(button,image:pointer)
  proc gtk_button_set_always_show_image(button:pointer, visible:cint)
  proc gtk_text_buffer_create_tag(buffer:pointer, name, first:cstring):pointer {.varargs.}
  proc gtk_text_buffer_get_iter_at_line(buffer,iter:pointer,line:cint)
  proc gtk_text_iter_forward_to_line_end(iter:pointer):cint
  proc gtk_text_buffer_apply_tag(buffer,tag,first,last:pointer)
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
  proc gtk_editable_set_position(widget:pointer, pos:cint)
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
  proc gtk_scrolled_window_get_vadjustment(widget:pointer):pointer
  proc gtk_adjustment_get_upper(adjustment:pointer):cdouble
  proc gtk_adjustment_set_value(adjustment:pointer, value:cdouble)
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
  const PixbufLib = "libgdk_pixbuf-2.0.so.0"
  proc gdk_pixbuf_new(space, alpha, bits, width, height: cint):pointer {.importc, cdecl, dynlib:PixbufLib.}
  proc gdk_pixbuf_scale_simple(p:pointer,width,height,filter:cint):pointer {.importc, cdecl, dynlib:PixbufLib.}
  proc gdk_pixbuf_get_pixels(p:pointer):ptr UncheckedArray[byte] {.importc, cdecl, dynlib:PixbufLib.}
  proc g_object_unref(p:pointer) {.importc, cdecl, dynlib:"libgobject-2.0.so.0".}
  proc g_object_set(p:pointer,property:cstring) {.varargs,importc, cdecl, dynlib:"libgobject-2.0.so.0".}
  proc g_free(data: pointer) {.importc, cdecl, dynlib: "libglib-2.0.so.0".}
  proc g_signal_connect_data(widget: pointer, name: cstring, callback, data, destroy: pointer,
                             flags: cint): culong {.importc, cdecl, dynlib: "libgobject-2.0.so.0".}
  type Window* = ref object
    root, css, surface: pointer
    page: Action
    symbols: array[7,int]
    theme: VisualTheme
    tags: array[Highlight, pointer]
    widgets: array[Field,pointer]
    changing, fromStart: bool
    pendingScroll: int
    next: Action

  proc clicked(widget, data: pointer) {.cdecl.} =
    let w = cast[Window](data)
    if w.changing or w.next != idle: return
    for field in Field:
      if w.widgets[field] == widget:
        w.next = case field
          of prompt,Field.send: submit
          of password: updateKey
          of apply: updateSetting
          of change: updateModel
          of activity: inspect
          of setting: selectSetting
          of provider: selectProvider
          of themePicker: selectTheme
          of chatTab..setKey: Action(ord(showChat) + ord(field) - ord(chatTab))
          else: idle
        return

  proc closed(widget, event, data: pointer): cint {.cdecl.} =
    cast[Window](data).next = closeWindow
    return 1 # wait for the pending turn before disposing the widgets

  proc scaled(p:pointer, width,height:int):pointer =
    result = gdk_pixbuf_scale_simple(p,width.cint,height.cint,0)
    g_object_unref(p)

  proc picture(art: PixelArt):pointer =
    let w = art[0].len
    let h = art.len
    let buf = gdk_pixbuf_new(0,0,8,w.cint,h.cint)
    let data = art.packedRgb()
    # GdkPixbuf does not guarantee trailing padding on the last row.
    copyMem(gdk_pixbuf_get_pixels(buf), data.cstring, data.len - ((4-w*3 mod 4) mod 4))
    scaled(buf,w*3,h*3)

  proc icon(w: Window, field: Field) =
    let index = ord(field)-ord(chatTab)
    let active = index == ord(w.page)-ord(showChat)
    let color = w.theme.tone(if active: Tone.accent else: Tone.note)
    let buf = gdk_pixbuf_new(0,1,8,9,9)
    let pixels = gdk_pixbuf_get_pixels(buf)
    for y,bits in TabSymbols[w.symbols[index]]:
      for x in 0..8:
        let at = (y*9+x)*4
        for c in 0..2: pixels[at+c] = byte((color shr ((2-c)*8)) and 255)
        pixels[at+3] = if (bits and (1 shl x)) != 0: 255 else: 0
    let bitmap = scaled(buf,18,18)
    gtk_button_set_image(w.widgets[field],gtk_image_new_from_pixbuf(bitmap))
    gtk_button_set_always_show_image(w.widgets[field],1)
    g_object_unref(bitmap)

  proc applyTheme*(w:Window, theme:VisualTheme) =
    const sheet = staticRead("gui.css")
    var css = sheet
    for key in Tone: css = css.replace("@" & $key & "@",webColor(theme.tone(key)))
    let context = gtk_widget_get_style_context(w.root)
    gtk_style_context_remove_class(context,($w.theme).cstring)
    gtk_style_context_add_class(context,($theme).cstring)
    w.theme = theme
    discard gtk_css_provider_load_from_data(w.css,css.cstring,-1,nil)
    w.changing = true
    gtk_combo_box_set_active(w.widgets[themePicker],ord(theme).cint)
    w.changing = false
    for f in chatTab..terminalTab: w.icon(f)
    for key,tag in w.tags:
      let color = theme.tone([Tone.accent,Tone.accent2,Tone.note,Tone.good,Tone.danger][ord(key)])
      g_object_set(tag,"foreground",webColor(color).cstring,nil)

  proc setIcon*(w: Window, slot, symbol: range[0..6]) =
    w.symbols[slot] = symbol

  proc selectPage*(w:Window, tab:Action, styleAs = idle) =
    if w.page == tab and styleAs == idle: return
    let content = if styleAs == idle: tab else: styleAs
    w.page = tab
    let style = gtk_widget_get_style_context(w.surface)
    if content in {showTerminal,showTrace}: gtk_style_context_add_class(style,"console")
    else: gtk_style_context_remove_class(style,"console")
    for f in chatTab..terminalTab: w.icon(f)
    let placeholder = if content == showTerminal: "Message ou commande  ·  /  /quit" else: "Écrivez un message…"
    gtk_entry_set_placeholder_text(w.widgets[prompt],placeholder.cstring)

  proc highlight*(w:Window,line:int,style:Highlight) =
    var first,last:array[16,pointer]
    let buffer = gtk_text_view_get_buffer(w.widgets[conversation])
    gtk_text_buffer_get_iter_at_line(buffer,addr first,line.cint)
    last = first
    discard gtk_text_iter_forward_to_line_end(addr last)
    gtk_text_buffer_apply_tag(buffer,w.tags[style],addr first,addr last)

  proc openWindow*(title: string, defaults: static bool = true): Window =
    if gtk_init_check(nil,nil) == 0: raise newException(IOError, "No graphical display available")
    let w = Window(root: gtk_window_new(0))
    for i in 0..6: w.symbols[i] = i
    gtk_window_set_default_size(w.root, 1030, 710)
    gtk_window_set_title(w.root,title.cstring)
    gtk_widget_set_name(w.root,"nimagent")
    w.css = gtk_css_provider_new()
    gtk_style_context_add_provider_for_screen(gtk_widget_get_screen(w.root),w.css,600)
    let frame = gtk_box_new(1,0)
    let main = gtk_box_new(1,10)
    let top = gtk_box_new(0,14)
    gtk_widget_set_name(top,"summit")
    gtk_container_add(w.root,frame)
    gtk_box_pack_start(frame,top,0,1,0)
    gtk_box_pack_start(frame,main,1,1,0)
    gtk_container_set_border_width(main,14)
    gtk_widget_set_margin_start(main,6)
    gtk_widget_set_margin_end(main,6)
    let logo = picture(Crest)
    gtk_window_set_icon(w.root,logo)
    let mark = gtk_image_new_from_pixbuf(logo)
    g_object_unref(logo)
    gtk_widget_set_margin_start(mark,20)
    let titles = gtk_box_new(1,2)
    gtk_widget_set_valign(titles,3)
    let wordmark = gtk_label_new("NIMAGENT")
    gtk_label_set_xalign(wordmark,0)
    gtk_widget_set_name(wordmark,"wordmark")
    gtk_box_pack_start(top,mark,0,1,0)
    gtk_box_pack_start(top,titles,1,1,0)
    gtk_box_pack_start(titles,wordmark,0,1,0)
    let view = picture(Vista)
    gtk_box_pack_end(top,gtk_image_new_from_pixbuf(view),0,1,0)
    g_object_unref(view)
    let tabs = gtk_box_new(0,3)
    gtk_widget_set_name(tabs,"nav")
    let actions = gtk_box_new(0,8)
    let secret = gtk_box_new(0,8)
    let chat = gtk_scrolled_window_new(nil,nil)
    w.surface = chat
    gtk_widget_set_name(chat,"surface")
    let input = gtk_box_new(0,8)
    let settings = gtk_box_new(0,8)
    let inference = gtk_box_new(0,8)
    for row in [tabs,chat,actions,input,settings,inference,secret]:
      gtk_box_pack_start(main,row,cint(row == chat),1,0)
    for field in Field:
      let widget = case field
        of heading,status,namePlate: gtk_label_new("")
        of conversation: gtk_text_view_new()
        of prompt,value,model,password: gtk_entry_new()
        of setting,choice,provider,themePicker: gtk_combo_box_text_new()
        of Field.send: gtk_button_new_with_label("Envoyer")
        of apply: gtk_button_new_with_label("Appliquer")
        of change: gtk_button_new_with_label("Changer de modèle")
        of activity: gtk_button_new_with_label("Activité")
        of chatTab..setKey:
          when defaults: gtk_button_new_with_label(labels[ord(field)-ord(chatTab)].cstring)
          else: gtk_button_new_with_label("")
      w.widgets[field] = widget
      gtk_widget_set_name(widget,($field).cstring)
      if field in {heading,status,namePlate}:
        gtk_label_set_xalign(widget,0)
        gtk_label_set_ellipsize(widget,3)
      if field == conversation:
        gtk_container_add(chat,widget)
        gtk_text_view_set_editable(widget,0)
        gtk_text_view_set_cursor_visible(widget,0)
        gtk_text_view_set_wrap_mode(widget,3)
        let buffer = gtk_text_view_get_buffer(widget)
        for style in Highlight:
          w.tags[style] = gtk_text_buffer_create_tag(buffer,nil,"weight",
            (if style == hlDetail: 400.cint else: 700.cint),nil)
        gtk_text_view_set_left_margin(widget,18)
        gtk_text_view_set_right_margin(widget,18)
        gtk_text_view_set_top_margin(widget,12)
        gtk_text_view_set_bottom_margin(widget,12)
        gtk_text_view_set_pixels_above_lines(widget,5)
      elif field == activity:
        gtk_box_pack_end(tabs,widget,0,1,0)
      elif field == themePicker:
        for label in ThemeLabels: gtk_combo_box_text_append_text(widget,label.cstring)
        gtk_widget_set_valign(widget,3)
        gtk_widget_set_tooltip_text(widget,"Thème de la fenêtre et du terminal")
        gtk_box_pack_start(top,widget,0,0,0)
      elif field == namePlate:
        gtk_widget_set_name(widget,"name")
        gtk_box_pack_start(titles,widget,0,1,0)
      elif field == heading: discard
      else:
        let row = case field
          of prompt, Field.send: input
          of setting, value, choice, apply: settings
          of provider, model, change: inference
          of chatTab..terminalTab: tabs
          of backPage..loadCopy: actions
          of password, setKey: secret
          else: main
        gtk_box_pack_start(row,widget,cint(field notin {Field.send,apply,change,activity,status,setKey}),1,0)
      let signal = case field
        of Field.send,apply,change,activity,chatTab..setKey: "clicked"
        of setting, provider, themePicker: "changed"
        of prompt,password: "activate"
        else: ""
      if signal.len > 0:
        discard g_signal_connect_data(widget,signal.cstring,cast[pointer](clicked),cast[pointer](w),nil,0)
    gtk_box_pack_start(titles,w.widgets[heading],0,1,0)
    w.applyTheme(visualTheme())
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
    of heading,status,namePlate: gtk_label_set_text(handle,text.cstring)
    of conversation:
      let buffer = gtk_text_view_get_buffer(handle)
      gtk_text_buffer_set_text(buffer,text.cstring,-1)
      w.fromStart = false
      w.pendingScroll = 3
    of prompt,value,model,password: gtk_entry_set_text(handle,text.cstring)
    of Field.send,apply,change,activity,chatTab..setKey:
      gtk_button_set_label(handle,text.cstring)
      if field == Field.send:
        let context = gtk_widget_get_style_context(handle)
        if text == "Arrêter": gtk_style_context_add_class(context,"stopping")
        else: gtk_style_context_remove_class(context,"stopping")
    else: discard

  proc scrollStart*(w: Window) =
    let widget = w.widgets[conversation]
    let buffer = gtk_text_view_get_buffer(widget)
    # GtkTextIter is an opaque stack value (14 fields with pointer alignment).
    var iter: array[16, pointer]
    gtk_text_buffer_get_start_iter(buffer,addr iter)
    gtk_text_buffer_place_cursor(buffer,addr iter)
    w.fromStart = true
    w.pendingScroll = 3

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
  proc focus*(w: Window) =
    gtk_widget_grab_focus(w.widgets[prompt])
    gtk_editable_set_position(w.widgets[prompt],-1)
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
    # Replacing a long transcript invalidates the line heights. GTK settles
    # these over multiple layout passes. Avoid queuing competing animations
    # on every streamed chunk, and release scrolling back to the reader.
    if w.pendingScroll > 0:
      let adj = gtk_scrolled_window_get_vadjustment(w.surface)
      gtk_adjustment_set_value(adj,if w.fromStart: 0.0 else: gtk_adjustment_get_upper(adj))
      dec w.pendingScroll
    result = w.next
    w.next = idle
  proc dispose*(w: Window) =
    w.changing = true
    gtk_style_context_remove_provider_for_screen(gtk_widget_get_screen(w.root),w.css)
    g_object_unref(w.css)
    gtk_widget_destroy(w.root)
elif NimAgentPlatformWindows:
  {.compile: "gui_win32.c".}
  {.passL: "-luser32 -lgdi32 -lshell32 -lole32".}
  type Window* = distinct pointer
  proc skin(w:Window, crest,vista,glyphs:pointer) {.cdecl,importc: "nag_skin".}
  proc colors(w:Window, theme:cint, rgb:pointer) {.cdecl,importc: "nag_theme".}
  proc mono(w:Window, flag:cint) {.cdecl,importc: "nag_mono".}
  proc setSymbol(w: Window, slot, symbol: cint) {.cdecl,importc: "nag_symbol".}
  proc setIcon*(w: Window, slot, symbol: range[0..6]) = w.setSymbol(cint(slot), cint(symbol))
  proc selectPage*(w:Window,tab:Action, styleAs = idle) =
    let content = if styleAs == idle: tab else: styleAs
    mono(w,cint(content in {showTerminal,showTrace}))
  proc highlight*(w:Window,line:int,style:Highlight) =
    # Win32 EDIT has one foreground per control. Retain the plain-text headings.
    discard
  proc applyTheme*(w:Window, theme:VisualTheme) =
    var palette: array[Tone,cint]
    for key in Tone: palette[key] = theme.tone(key).cint
    colors(w,cint(theme),addr palette)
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
  proc openWindow*(title: string, defaults: static bool = true): Window =
    let ptrWin = make(newWideCString(title))
    if ptrWin == nil: raise newException(IOError,"Cannot open the local window")
    result = Window(ptrWin)
    var glyphs: array[7,array[9,cint]]
    for i, mask in TabSymbols:
      for row,bits in mask: glyphs[i][row] = bits.cint
    let logo = Crest.packedRgb(true)
    let view = Vista.packedRgb(true)
    doAssert logo.len == 80*26 and view.len == 468*36
    skin(result,logo.cstring,view.cstring,addr glyphs)
    for label in ThemeLabels: add(result,cint(themePicker),newWideCString(label))
    result.applyTheme(visualTheme())
    when defaults:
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
