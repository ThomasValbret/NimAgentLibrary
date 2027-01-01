/* Native controls for the optional, in-process local agent window. */
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <stdlib.h>
#include <shlobj.h>

enum { HEAD, CHAT, PROMPT, SEND, SETTING, VALUE, CHOICE, APPLY, PROVIDER,
       MODEL, CHANGE, ACTIVITY, STATUS,
       CHAT_TAB, STATS_TAB, CONTEXT_TAB, TRACE_TAB, COMMAND_TAB, SESSION_TAB, TERMINAL_TAB,
       PREV_PAGE, NEXT_PAGE, SKILL_DIR, SAVE_COPY, LOAD_COPY, SET_KEY, PASSWORD_INPUT, NAME_PLATE, THEME_PICKER, FIELD_COUNT };
enum { WAIT, SUBMIT, UPDATE_SETTING, UPDATE_MODEL, INSPECT, SELECT_SETTING,
       SELECT_PROVIDER, CLOSE_WINDOW, SHOW_CHAT, SELECT_THEME = SHOW_CHAT + SET_KEY - CHAT_TAB + 1 };
/* Matches identity.Tone, with one constant surface for the illustrated masthead. */
enum { BG, PANEL, WELL, CONTROL_BG, EDGE, FG, NOTE, ACCENT, ON_ACCENT, TINT,
       ACTIVE, MUTED, ACCENT2, GOOD, DANGER, NIGHT, TONE_COUNT };
typedef struct {
  HWND root, field[FIELD_COUNT];
  HFONT font, title, caption, mono;
  BOOL isMono;
  int theme, glyphs[7][9], symbols[7];
  COLORREF rgb[TONE_COUNT];
  HBRUSH brush[TONE_COUNT];
  unsigned char crest[80*26], vista[468*36];
  int action;
  BOOL shown[FIELD_COUNT];
} Panel;
static const WCHAR class_name[] = L"NimAgentLocalWindow";

static void place(Panel *p, int id, int x, int y, int width, int height) {
  MoveWindow(p->field[id], x, y, width, height, TRUE);
}
static void layout(Panel *p) {
  RECT r;
  if (!p || !p->field[THEME_PICKER] || !GetClientRect(p->root, &r)) return;
  int width = r.right-32, y = r.bottom-44, mid = width*45/100;
  int art = r.right >= 1000 ? 468 : 312;
  place(p, NAME_PLATE, 109, 38, r.right-art-246, 30);
  place(p, HEAD, 110, 72, r.right-art-246, 23);
  place(p, THEME_PICKER, r.right-art-116, 40, 100, 160);
  place(p, ACTIVITY, width-66, 120, 82, 36);
  place(p, STATUS, 16, y, width, 28);
  int n = 0;
  while (n < 7 && p->shown[CHAT_TAB+n]) ++n;
  /* Give long names more space, even with Terminal installed. */
  const int weights[] = {144,126,108,90,137,100,110};
  int sum = 0, at = 16;
  for (int i=0; i<n; ++i) sum += weights[p->symbols[i]];
  for (int i=0; i<n; ++i) {
    int w = (width-86)*weights[p->symbols[i]]/sum;
    place(p, CHAT_TAB+i, at, 120, w-3, 36);
    at += w;
  }
  if (p->shown[PASSWORD_INPUT]) {
    y -= 42;
    place(p, PASSWORD_INPUT, 16, y, width-172, 30);
    place(p, SET_KEY, width-148, y, 164, 30);
  }
  int actions=0;
  for (int i=PREV_PAGE;i<=LOAD_COPY;++i) actions+=p->shown[i];
  if (actions) {
    y -= 42;
    int x=16;
    for (int i=PREV_PAGE;i<=LOAD_COPY;++i) if(p->shown[i]) {
      place(p,i,x,y,width/actions-6,32);
      x+=width/actions;
    }
  }
  if (p->shown[PROVIDER]) {
    y -= 42;
    place(p, PROVIDER, 16, y, p->shown[MODEL] ? mid-8 : width-196, 260);
    place(p, MODEL, mid+16, y, width-mid-196, 29);
    place(p, CHANGE, width-172, y-1, 188, 31);
  }
  if (p->shown[SETTING]) {
    y -= 42;
    place(p, SETTING, 16, y, mid-8, 320);
    place(p, VALUE, mid+16, y, width-mid-124, 29);
    place(p, CHOICE, mid+16, y, width-mid-124, 275);
    place(p, APPLY, width-100, y-1, 116, 31);
  }
  if (p->shown[PROMPT]) {
    y -= 48;
    place(p, PROMPT, 16, y, width-124, 32);
    place(p, SEND, width-100, y, 116, 32);
  }
  place(p, CHAT, 16, 168, width, y-182);
  InvalidateRect(p->root,NULL,TRUE);
}
void nag_symbol(Panel *p, int slot, int symbol) {
  p->symbols[slot] = symbol;
  layout(p);
  InvalidateRect(p->field[CHAT_TAB + slot], NULL, TRUE);
}
void nag_skin(Panel *p, const void *crest, const void *vista, const void *glyphs) {
  memcpy(p->crest,crest,sizeof(p->crest));
  memcpy(p->vista,vista,sizeof(p->vista));
  memcpy(p->glyphs,glyphs,sizeof(p->glyphs));
  for (int i=0;i<7;++i) p->symbols[i]=i;
}
void nag_mono(Panel *p, int value) {
  p->isMono = value;
  SendMessageW(p->field[CHAT],WM_SETFONT,(WPARAM)(value ? p->mono : p->font),TRUE);
}
void nag_theme(Panel *p, int theme, const int *rgb) {
  p->theme = theme;
  for (int i=0;i<TONE_COUNT;++i) {
    if (p->brush[i]) DeleteObject(p->brush[i]);
    int c = i == NIGHT ? 0x151d2b : rgb[i];
    p->rgb[i] = RGB(c>>16,c>>8,c);
    p->brush[i] = CreateSolidBrush(p->rgb[i]);
  }
  SendMessageW(p->field[THEME_PICKER],CB_SETCURSEL,theme,0);
  RedrawWindow(p->root,NULL,NULL,RDW_INVALIDATE|RDW_ERASE|RDW_ALLCHILDREN);
}
static void art(HDC dc, const void *bits, int x, int y, int width, int height, int scale) {
  BITMAPINFO b = {0};
  b.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  b.bmiHeader.biWidth = width;
  b.bmiHeader.biHeight = -height;
  b.bmiHeader.biPlanes = 1;
  b.bmiHeader.biBitCount = 24;
  b.bmiHeader.biCompression = BI_RGB;
  StretchDIBits(dc,x,y,width*scale,height*scale,0,0,width,height,bits,&b,DIB_RGB_COLORS,SRCCOPY);
}
static void backdrop(Panel *p, HDC dc) {
  RECT r;
  GetClientRect(p->root,&r);
  FillRect(dc,&r,p->brush[BG]);
  r.bottom = 108;
  FillRect(dc,&r,p->brush[NIGHT]);
  int scale = r.right >= 1000 ? 3 : 2;
  art(dc,p->crest,17,15,26,26,3);
  art(dc,p->vista,r.right-156*scale,108-36*scale,156,36,scale);
  HFONT old = SelectObject(dc,p->caption);
  SetBkMode(dc,TRANSPARENT);
  SetTextColor(dc,RGB(237,196,126));
  TextOutW(dc,110,16,L"N I M A G E N T",15);
  SelectObject(dc,old);
}
static void drawButton(Panel *p, DRAWITEMSTRUCT *item) {
  HDC dc = item->hDC;
  int id = item->CtlID;
  RECT r = item->rcItem;
  WCHAR label[160];
  GetWindowTextW(item->hwndItem,label,160);
  BOOL tab = id >= CHAT_TAB && id <= TERMINAL_TAB;
  BOOL disabled = (item->itemState & ODS_DISABLED) != 0;
  BOOL primary = (id==SEND || id==SET_KEY) && !disabled;
  BOOL selected = tab && disabled;
  int fill = primary ? (wcscmp(label,L"Arr\u00eater")==0 ? DANGER : ACCENT) :
    (item->itemState & ODS_SELECTED) || selected ? ACTIVE :
    tab ? BG : id==APPLY || id==CHANGE ? TINT : CONTROL_BG;
  int text = primary ? ON_ACCENT : selected ? FG : disabled ? MUTED : tab ? NOTE : FG;
  int radius = p->theme == 1 ? 5 : p->theme == 2 ? 22 : 14;
  FillRect(dc,&r,p->brush[BG]);
  HPEN pen = CreatePen(PS_SOLID,1,p->rgb[selected ? ACCENT2 : tab || primary ? fill : EDGE]);
  HPEN oldPen = SelectObject(dc,pen);
  HBRUSH old = SelectObject(dc,p->brush[fill]);
  RoundRect(dc,0,0,r.right,r.bottom,radius,radius);
  SelectObject(dc,oldPen);
  DeleteObject(pen);
  SelectObject(dc,old);
  if (item->itemState & ODS_FOCUS) {
    RECT focus = r;
    InflateRect(&focus,-3,-3);
    DrawFocusRect(dc,&focus);
  }
  SetBkMode(dc,TRANSPARENT);
  SetTextColor(dc,p->rgb[text]);
  if (tab) {
    SIZE size;
    GetTextExtentPoint32W(dc,label,lstrlenW(label),&size);
    int left = max(4,(r.right-size.cx-24)/2);
    for (int y=0;y<9;++y) for (int x=0;x<9;++x) {
      if (!(p->glyphs[p->symbols[id-CHAT_TAB]][y] & (1<<x))) continue;
      int xx=left+x*2, yy=(r.bottom-18)/2+y*2;
      RECT pixel = {xx,yy,xx+2,yy+2};
      FillRect(dc,&pixel,p->brush[selected ? ACCENT : NOTE]);
    }
    if (selected) {
      RECT mark = {8,r.bottom-3,r.right-8,r.bottom-1};
      FillRect(dc,&mark,p->brush[ACCENT]);
    }
    r.left = left+24;
  }
  DrawTextW(dc,label,-1,&r,DT_SINGLELINE|DT_VCENTER|DT_NOPREFIX|DT_END_ELLIPSIS|(tab ? DT_LEFT : DT_CENTER));
}
static LRESULT CALLBACK process(HWND hwnd, UINT message, WPARAM w, LPARAM l) {
  Panel *p = (Panel *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
  if (message == WM_NCCREATE) {
    p = (Panel *)((CREATESTRUCTW *)l)->lpCreateParams;
    p->root = hwnd;
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)p);
  }
  if (p) switch (message) {
    case WM_ERASEBKGND:
      if (!p->brush[BG]) break;
      backdrop(p,(HDC)w);
      return 1;
    case WM_DRAWITEM:
      if (!p->brush[BG] || ((DRAWITEMSTRUCT *)l)->CtlType != ODT_BUTTON) break;
      drawButton(p,(DRAWITEMSTRUCT *)l);
      return TRUE;
    case WM_CTLCOLORSTATIC: case WM_CTLCOLOREDIT: case WM_CTLCOLORLISTBOX: {
      if (!p->brush[BG]) break;
      int id = GetDlgCtrlID((HWND)l);
      int bg = id==HEAD || id==NAME_PLATE ? NIGHT : id==STATUS ? BG :
        id==CHAT && !p->isMono ? PANEL : WELL;
      SetBkColor((HDC)w,p->rgb[bg]);
      SetTextColor((HDC)w,bg==NIGHT ? RGB(248,233,208) : p->rgb[id==STATUS ? NOTE : FG]);
      return (LRESULT)p->brush[bg];
    }
    case WM_GETMINMAXINFO:
      ((MINMAXINFO *)l)->ptMinTrackSize.x = 932;
      ((MINMAXINFO *)l)->ptMinTrackSize.y = 526;
      return 0;
    case WM_SIZE: layout(p); return 0;
    case WM_CLOSE: p->action = CLOSE_WINDOW; return 0;
    case WM_COMMAND:
      if (!p->action && HIWORD(w) == BN_CLICKED) {
        if (LOWORD(w)>=CHAT_TAB && LOWORD(w)<=SET_KEY)
          p->action = SHOW_CHAT + LOWORD(w) - CHAT_TAB;
        switch (LOWORD(w)) {
          case SEND: p->action = SUBMIT; break;
          case APPLY: p->action = UPDATE_SETTING; break;
          case CHANGE: p->action = UPDATE_MODEL; break;
          case ACTIVITY: p->action = INSPECT; break;
        }
      } else if (!p->action && HIWORD(w) == CBN_SELCHANGE) {
        if (LOWORD(w) == SETTING) p->action = SELECT_SETTING;
        if (LOWORD(w) == PROVIDER) p->action = SELECT_PROVIDER;
        if (LOWORD(w) == THEME_PICKER) p->action = SELECT_THEME;
      }
      return 0;
  }
  return DefWindowProcW(hwnd, message, w, l);
}

void nag_close(Panel *p) {
  if (p->root) DestroyWindow(p->root);
  if (p->font) DeleteObject(p->font);
  if (p->title) DeleteObject(p->title);
  if (p->caption) DeleteObject(p->caption);
  if (p->mono) DeleteObject(p->mono);
  for (int i=0;i<TONE_COUNT;++i) if(p->brush[i]) DeleteObject(p->brush[i]);
  free(p);
}
Panel *nag_open(LPCWSTR title) {
  HINSTANCE instance = GetModuleHandleW(NULL);
  WNDCLASSW cls = {0};
  cls.lpfnWndProc = process;
  cls.hInstance = instance;
  cls.hCursor = LoadCursorW(NULL,IDC_ARROW);
  cls.hbrBackground = (HBRUSH)(COLOR_BTNFACE+1);
  cls.lpszClassName = class_name;
  if (!RegisterClassW(&cls) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return NULL;
  Panel *p = (Panel *)calloc(1,sizeof(Panel));
  if (!p) return NULL;
  if (!CreateWindowW(class_name,title,WS_OVERLAPPEDWINDOW|WS_CLIPCHILDREN,CW_USEDEFAULT,CW_USEDEFAULT,
                     1050,750,NULL,NULL,instance,p)) { free(p); return NULL; }
  p->title = CreateFontW(-24,0,0,0,FW_BOLD,0,0,0,DEFAULT_CHARSET,0,0,0,0,L"Segoe UI");
  p->caption = CreateFontW(-12,0,0,0,FW_BOLD,0,0,0,DEFAULT_CHARSET,0,0,0,0,L"Segoe UI");
  p->mono = CreateFontW(-16,0,0,0,FW_NORMAL,0,0,0,DEFAULT_CHARSET,0,0,0,0,L"Consolas");
  p->font = CreateFontW(-15,0,0,0,FW_NORMAL,0,0,0,DEFAULT_CHARSET,0,0,0,0,L"Segoe UI");
  for (int i=0; i<FIELD_COUNT; ++i) {
    DWORD style = WS_CHILD | WS_VISIBLE, extra = 0;
    LPCWSTR name = L"BUTTON", label = L"";
    switch (i) {
      case HEAD: case NAME_PLATE: case STATUS:
        name = L"STATIC"; style |= SS_NOPREFIX | SS_ENDELLIPSIS; break;
      case CHAT:
        name = L"EDIT"; extra = WS_EX_CLIENTEDGE;
        style |= ES_MULTILINE | ES_READONLY | ES_AUTOVSCROLL | WS_VSCROLL; break;
      case PASSWORD_INPUT: style |= ES_PASSWORD; /* fall through */
      case PROMPT: case MODEL: case VALUE:
        name = L"EDIT"; extra = WS_EX_CLIENTEDGE;
        style |= ES_AUTOHSCROLL | WS_TABSTOP; break;
      case SETTING: case CHOICE: case PROVIDER: case THEME_PICKER:
        name = L"COMBOBOX"; style |= CBS_DROPDOWNLIST | WS_VSCROLL | WS_TABSTOP; break;
      case SEND: label = L"Envoyer"; break;
      case APPLY: label = L"Appliquer"; break;
      case CHANGE: label = L"Changer de mod\u00e8le"; break;
      case ACTIVITY: label = L"Activit\u00e9"; break;
    }
    if (label[0] || (i>=CHAT_TAB && i<=SET_KEY)) style |= WS_TABSTOP | BS_OWNERDRAW;
    p->field[i] = CreateWindowExW(extra,name,label,style,0,0,20,20,p->root,
                                 (HMENU)(INT_PTR)i,instance,NULL);
    if (!p->field[i]) { nag_close(p); return NULL; }
    p->shown[i] = TRUE;
    SendMessageW(p->field[i], WM_SETFONT,(WPARAM)(i == NAME_PLATE ? p->title : p->font),TRUE);
  }
  SendMessageW(p->field[PROMPT],EM_SETLIMITTEXT,65536,0);
  SendMessageW(p->field[PASSWORD_INPUT],EM_SETLIMITTEXT,4096,0);
  SendMessageW(p->field[CHAT],EM_SETLIMITTEXT,0,0);
  layout(p);
  ShowWindow(p->root,SW_SHOWNORMAL);
  SetFocus(p->field[PROMPT]);
  return p;
}
void nag_scroll_start(Panel *p) {
  SendMessageW(p->field[CHAT],EM_SETSEL,0,0);
  SendMessageW(p->field[CHAT],WM_VSCROLL,SB_TOP,0);
}
void nag_focus_password(Panel *p) { SetFocus(p->field[PASSWORD_INPUT]); }
void nag_focus(Panel *p) {
  SetFocus(p->field[PROMPT]);
  SendMessageW(p->field[PROMPT],EM_SETSEL,(WPARAM)-1,-1);
}
void nag_set(Panel *p, int id, LPCWSTR text) {
  SetWindowTextW(p->field[id],text);
  if (id == CHAT) {
    SendMessageW(p->field[id],EM_SETSEL,(WPARAM)-1,-1);
    SendMessageW(p->field[id],WM_VSCROLL,SB_BOTTOM,0);
  }
}
int nag_get(Panel *p, int id, LPWSTR text, int length) {
  if (GetWindowTextLengthW(p->field[id]) >= length) return -1;
  return GetWindowTextW(p->field[id],text,length);
}
void nag_show(Panel *p, int id, int visible) {
  if (p->shown[id] != visible) {
    p->shown[id] = visible;
    ShowWindow(p->field[id],visible ? SW_SHOW : SW_HIDE);
    layout(p);
  }
}
void nag_enable(Panel *p, int id, int enabled) { EnableWindow(p->field[id],enabled); }
int nag_select(Panel *p, int id, int pos) {
  return (int)SendMessageW(p->field[id],pos == -2 ? CB_GETCURSEL :
    (pos == -1 ? CB_RESETCONTENT : CB_SETCURSEL),(WPARAM)pos,0);
}
void nag_add(Panel *p, int id, LPCWSTR item) {
  SendMessageW(p->field[id],CB_ADDSTRING,0,(LPARAM)item);
}
int nag_step(Panel *p) {
  MSG msg;
  for (int i=0; !p->action && i<32 && PeekMessageW(&msg,NULL,0,0,PM_REMOVE); ++i) {
    if (msg.message == WM_QUIT) { p->action = CLOSE_WINDOW; break; }
    if (msg.message == WM_KEYDOWN && msg.wParam == VK_RETURN &&
        (msg.hwnd == p->field[PROMPT] || msg.hwnd == p->field[PASSWORD_INPUT])) {
      p->action = msg.hwnd == p->field[PROMPT] ? SUBMIT : SHOW_CHAT + SET_KEY - CHAT_TAB;
      break;
    }
    if (!IsDialogMessageW(p->root,&msg)) {
      TranslateMessage(&msg);
      DispatchMessageW(&msg);
    }
  }
  int result = p->action;
  p->action = WAIT;
  return result;
}

int nag_folder(Panel *p, LPCWSTR title, LPWSTR path) {
  HRESULT hr = OleInitialize(NULL);
  BROWSEINFOW b = {0};
  b.hwndOwner = p->root;
  b.lpszTitle = title;
  b.ulFlags = BIF_RETURNONLYFSDIRS | BIF_NEWDIALOGSTYLE;
  LPITEMIDLIST item = SHBrowseForFolderW(&b);
  BOOL ok = item && SHGetPathFromIDListW(item,path);
  if (item) CoTaskMemFree(item);
  if (SUCCEEDED(hr)) OleUninitialize();
  return ok;
}
