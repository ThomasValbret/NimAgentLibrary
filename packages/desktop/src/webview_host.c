/* WebView2 STA host. Static handlers live for the lifetime of the one window. */
#define COBJMACROS
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <commdlg.h>
#include <wincred.h>
#include <WebView2.h>

static HWND window;
static ICoreWebView2Controller *controller;
static ICoreWebView2 *view;
static WCHAR origin[128], login[4096];
static const WCHAR title[] = L"NimAgent \u00b7 Console distante";

int na_init(void) {
  SetProcessDPIAware();
  return SUCCEEDED(CoInitializeEx(NULL, COINIT_APARTMENTTHREADED));
}
void na_message(LPCWSTR text) {
  MessageBoxW(window, text, title, MB_ICONERROR | MB_OK);
}
int na_file(LPWSTR name, int len) {
  OPENFILENAMEW dialog = {0};
  dialog.lStructSize = sizeof(dialog);
  dialog.lpstrFile = name;
  dialog.nMaxFile = len;
  dialog.lpstrTitle = L"Ouvrir une flotte de confiance";
  dialog.lpstrFilter = L"Flotte NimAgent (*.json)\0*.json\0";
  dialog.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR | OFN_DONTADDTORECENT;
  return GetOpenFileNameW(&dialog);
}
int na_password(LPCWSTR text, LPWSTR result, int size) {
  CREDUI_INFOW ui = {0};
  ui.cbSize = sizeof(ui);
  ui.pszCaptionText = title;
  ui.pszMessageText = text;
  WCHAR user[64] = L"NimAgent";
  BOOL save = FALSE;
  return CredUIPromptForCredentialsW(&ui, L"NimAgent Desktop", NULL, 0,
    user, 64, result, size, &save, CREDUI_FLAGS_GENERIC_CREDENTIALS |
    CREDUI_FLAGS_DO_NOT_PERSIST | CREDUI_FLAGS_ALWAYS_SHOW_UI |
    CREDUI_FLAGS_KEEP_USERNAME | CREDUI_FLAGS_EXCLUDE_CERTIFICATES) == NO_ERROR;
}

static void resize(void) {
  RECT bounds;
  if (controller && GetClientRect(window, &bounds))
    ICoreWebView2Controller_put_Bounds(controller, bounds);
}
static LRESULT CALLBACK handle(HWND hwnd, UINT msg, WPARAM w, LPARAM l) {
  switch (msg) {
  case WM_SIZE: resize(); return 0;
  case WM_SETFOCUS:
    if (controller) ICoreWebView2Controller_MoveFocus(controller, COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
    return 0;
  case WM_DESTROY: PostQuitMessage(0); return 0;
  }
  return DefWindowProcW(hwnd, msg, w, l);
}
static HRESULT failed(void) {
  na_message(L"Impossible d'ouvrir la vue. Installez Microsoft Edge WebView2 Runtime.");
  PostMessageW(window, WM_CLOSE, 0, 0);
  return E_FAIL;
}
#define HANDLER(Type, name) \
static HRESULT STDMETHODCALLTYPE name##Query(Type *self, REFIID iid, void **out) { \
  if (!out) return E_POINTER; \
  *out = NULL; \
  if (!IsEqualIID(iid, &IID_IUnknown) && !IsEqualIID(iid, &IID_##Type)) return E_NOINTERFACE; \
  *out = self; return S_OK; \
} \
static ULONG STDMETHODCALLTYPE name##Retain(Type *self) { (void)self; return 2; } \
static ULONG STDMETHODCALLTYPE name##Release(Type *self) { (void)self; return 1; } \
static Type##Vtbl name##Vtbl = { name##Query, name##Retain, name##Release, name##Invoke }; \
static Type name = { &name##Vtbl }

static HRESULT STDMETHODCALLTYPE navigationInvoke(ICoreWebView2NavigationStartingEventHandler *self,
    ICoreWebView2 *sender, ICoreWebView2NavigationStartingEventArgs *args) {
  LPWSTR uri = NULL;
  if (FAILED(ICoreWebView2NavigationStartingEventArgs_get_Uri(args, &uri)) ||
      !uri || wcscmp(uri, origin) != 0)
    ICoreWebView2NavigationStartingEventArgs_put_Cancel(args, TRUE);
  CoTaskMemFree(uri);
  return S_OK;
}
HANDLER(ICoreWebView2NavigationStartingEventHandler, navigation);
static HRESULT STDMETHODCALLTYPE popupInvoke(ICoreWebView2NewWindowRequestedEventHandler *self,
    ICoreWebView2 *sender, ICoreWebView2NewWindowRequestedEventArgs *args) {
  return ICoreWebView2NewWindowRequestedEventArgs_put_Handled(args, TRUE);
}
HANDLER(ICoreWebView2NewWindowRequestedEventHandler, popup);
static HRESULT STDMETHODCALLTYPE loadedInvoke(ICoreWebView2NavigationCompletedEventHandler *self,
    ICoreWebView2 *sender, ICoreWebView2NavigationCompletedEventArgs *args) {
  LPWSTR uri = NULL;
  BOOL ok = FALSE;
  ICoreWebView2NavigationCompletedEventArgs_get_IsSuccess(args, &ok);
  if (login[0] && ok && SUCCEEDED(ICoreWebView2_get_Source(sender, &uri)) &&
      uri && wcscmp(uri, origin) == 0) {
    ICoreWebView2_ExecuteScript(sender, login, NULL);
    SecureZeroMemory(login, sizeof(login));
  }
  CoTaskMemFree(uri);
  return S_OK;
}
HANDLER(ICoreWebView2NavigationCompletedEventHandler, loaded);

static HRESULT STDMETHODCALLTYPE readyInvoke(ICoreWebView2CreateCoreWebView2ControllerCompletedHandler *self,
    HRESULT hr, ICoreWebView2Controller *created) {
  if (FAILED(hr) || !created) return failed();
  controller = created;
  ICoreWebView2Controller_AddRef(controller);
  if (FAILED(ICoreWebView2Controller_get_CoreWebView2(controller, &view))) return failed();
  ICoreWebView2Settings *settings = NULL;
  ICoreWebView2Settings4 *privacy = NULL;
  if (FAILED(ICoreWebView2_get_Settings(view, &settings))) return failed();
  ICoreWebView2Settings_put_AreDevToolsEnabled(settings, FALSE);
  ICoreWebView2Settings_put_AreDefaultContextMenusEnabled(settings, FALSE);
  ICoreWebView2Settings_put_IsWebMessageEnabled(settings, FALSE);
  ICoreWebView2Settings_put_AreHostObjectsAllowed(settings, FALSE);
  hr = ICoreWebView2Settings_QueryInterface(settings, &IID_ICoreWebView2Settings4, (void **)&privacy);
  ICoreWebView2Settings_Release(settings);
  if (FAILED(hr)) return failed();
  HRESULT a = ICoreWebView2Settings4_put_IsPasswordAutosaveEnabled(privacy, FALSE);
  HRESULT b = ICoreWebView2Settings4_put_IsGeneralAutofillEnabled(privacy, FALSE);
  ICoreWebView2Settings4_Release(privacy);
  EventRegistrationToken t;
  if (FAILED(a) || FAILED(b) ||
      FAILED(ICoreWebView2_add_NavigationStarting(view, &navigation, &t)) ||
      FAILED(ICoreWebView2_add_NewWindowRequested(view, &popup, &t)) ||
      FAILED(ICoreWebView2_add_NavigationCompleted(view, &loaded, &t))) return failed();
  resize();
  ICoreWebView2Controller_put_IsVisible(controller, TRUE);
  if (FAILED(ICoreWebView2_Navigate(view, origin))) return failed();
  return S_OK;
}
HANDLER(ICoreWebView2CreateCoreWebView2ControllerCompletedHandler, ready);
static HRESULT STDMETHODCALLTYPE environmentInvoke(ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler *self,
    HRESULT hr, ICoreWebView2Environment *env) {
  if (FAILED(hr) || !env ||
      FAILED(ICoreWebView2Environment_CreateCoreWebView2Controller(env, window, &ready))) return failed();
  return S_OK;
}
HANDLER(ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler, environment);

int na_open(LPCWSTR url, LPCWSTR script, LPCWSTR cache) {
  if (wcslen(url) >= 128 || wcslen(script) >= 4096) return 0;
  wcscpy(origin, url);
  wcscpy(login, script);
  HMODULE loader = LoadLibraryExW(L"WebView2Loader.dll", NULL, LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!loader) return 0;
  typedef HRESULT (STDAPICALLTYPE *Create)(PCWSTR, PCWSTR, ICoreWebView2EnvironmentOptions *,
    ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler *);
  Create create = (Create)GetProcAddress(loader, "CreateCoreWebView2EnvironmentWithOptions");
  if (!create) return 0;
  WNDCLASSW cls = {0};
  cls.lpfnWndProc = handle;
  cls.hInstance = GetModuleHandleW(NULL);
  cls.hCursor = LoadCursorW(NULL, IDC_ARROW);
  cls.lpszClassName = L"NimAgentDesktop";
  if (!RegisterClassW(&cls)) return 0;
  window = CreateWindowW(cls.lpszClassName, title, WS_OVERLAPPEDWINDOW,
    CW_USEDEFAULT, CW_USEDEFAULT, 1180, 820, NULL, NULL, cls.hInstance, NULL);
  if (!window) return 0;
  ShowWindow(window, SW_SHOWNORMAL);
  return SUCCEEDED(create(NULL, cache, NULL, &environment));
}

int na_pump(void) {
  MSG msg;
  for (int i = 0; i < 32 && PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE); ++i) {
    if (msg.message == WM_QUIT) {
      if (controller) ICoreWebView2Controller_Close(controller);
      if (view) ICoreWebView2_Release(view);
      if (controller) ICoreWebView2Controller_Release(controller);
      SecureZeroMemory(login, sizeof(login));
      CoUninitialize();
      return 0;
    }
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
  }
  return 1;
}
