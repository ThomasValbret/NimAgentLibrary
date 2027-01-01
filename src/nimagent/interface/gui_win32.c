/* Native controls for the optional, in-process local agent window. */
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <stdlib.h>
#include <shlobj.h>

enum { HEAD, CHAT, PROMPT, SEND, SETTING, VALUE, CHOICE, APPLY, PROVIDER,
       MODEL, CHANGE, ACTIVITY, STATUS,
       CHAT_TAB, STATS_TAB, CONTEXT_TAB, TRACE_TAB, COMMAND_TAB, SESSION_TAB, TERMINAL_TAB,
       PREV_PAGE, NEXT_PAGE, SKILL_DIR, SAVE_COPY, LOAD_COPY, SET_KEY, PASSWORD_INPUT, FIELD_COUNT };
enum { WAIT, SUBMIT, UPDATE_SETTING, UPDATE_MODEL, INSPECT, SELECT_SETTING,
       SELECT_PROVIDER, CLOSE_WINDOW, SHOW_CHAT };
typedef struct {
  HWND root, field[FIELD_COUNT];
  HFONT font;
  int action;
  BOOL shown[FIELD_COUNT];
} Panel;
static const WCHAR class_name[] = L"NimAgentLocalWindow";

static void place(Panel *p, int id, int x, int y, int width, int height) {
  MoveWindow(p->field[id], x, y, width, height, TRUE);
}
static void layout(Panel *p) {
  RECT r;
  if (!p || !p->field[PASSWORD_INPUT] || !GetClientRect(p->root, &r)) return;
  int width = r.right-32, y = r.bottom-44, mid = width*45/100;
  place(p, HEAD, 16, 20, width-128, 28);
  place(p, ACTIVITY, width-100, 12, 116, 32);
  place(p, STATUS, 16, y, width, 28);
  int n = p->shown[TERMINAL_TAB] ? 7 : 6;
  for (int i=0; i<n; ++i) place(p, CHAT_TAB+i, 16+(width*i)/n, 51, width/n-3, 32);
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
  place(p, CHAT, 16, 94, width, y-108);
}
static LRESULT CALLBACK process(HWND hwnd, UINT message, WPARAM w, LPARAM l) {
  Panel *p = (Panel *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
  if (message == WM_NCCREATE) {
    p = (Panel *)((CREATESTRUCTW *)l)->lpCreateParams;
    p->root = hwnd;
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)p);
  }
  if (p) switch (message) {
    case WM_GETMINMAXINFO:
      ((MINMAXINFO *)l)->ptMinTrackSize.x = 660;
      ((MINMAXINFO *)l)->ptMinTrackSize.y = 440;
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
      }
      return 0;
  }
  return DefWindowProcW(hwnd, message, w, l);
}

void nag_close(Panel *p) {
  if (p->root) DestroyWindow(p->root);
  if (p->font) DeleteObject(p->font);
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
  if (!CreateWindowW(class_name,title,WS_OVERLAPPEDWINDOW,CW_USEDEFAULT,CW_USEDEFAULT,
                     880,660,NULL,NULL,instance,p)) { free(p); return NULL; }
  p->font = CreateFontW(-17,0,0,0,FW_NORMAL,0,0,0,DEFAULT_CHARSET,0,0,0,0,L"Segoe UI");
  for (int i=0; i<FIELD_COUNT; ++i) {
    DWORD style = WS_CHILD | WS_VISIBLE, extra = 0;
    LPCWSTR name = L"BUTTON", label = L"";
    switch (i) {
      case HEAD: case STATUS:
        name = L"STATIC"; style |= SS_NOPREFIX | SS_ENDELLIPSIS; break;
      case CHAT:
        name = L"EDIT"; extra = WS_EX_CLIENTEDGE;
        style |= ES_MULTILINE | ES_READONLY | ES_AUTOVSCROLL | WS_VSCROLL; break;
      case PASSWORD_INPUT: style |= ES_PASSWORD; /* fall through */
      case PROMPT: case MODEL: case VALUE:
        name = L"EDIT"; extra = WS_EX_CLIENTEDGE;
        style |= ES_AUTOHSCROLL | WS_TABSTOP; break;
      case SETTING: case CHOICE: case PROVIDER:
        name = L"COMBOBOX"; style |= CBS_DROPDOWNLIST | WS_VSCROLL | WS_TABSTOP; break;
      case SEND: label = L"Envoyer"; break;
      case APPLY: label = L"Appliquer"; break;
      case CHANGE: label = L"Changer de mod\u00e8le"; break;
      case ACTIVITY: label = L"Activit\u00e9"; break;
    }
    if (label[0] || (i>=CHAT_TAB && i<=SET_KEY)) style |= WS_TABSTOP;
    p->field[i] = CreateWindowExW(extra,name,label,style,0,0,20,20,p->root,
                                 (HMENU)(INT_PTR)i,instance,NULL);
    if (!p->field[i]) { nag_close(p); return NULL; }
    p->shown[i] = TRUE;
    SendMessageW(p->field[i], WM_SETFONT,(WPARAM)p->font,TRUE);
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
void nag_focus(Panel *p) { SetFocus(p->field[PROMPT]); }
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
