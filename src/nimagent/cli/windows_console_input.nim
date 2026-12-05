## Foreground Windows console line polling for the active-run inbox.
## Never used for password/approval entry or redirected input.
import ../utils/platform

type
  ConsoleLineStatus* = enum
    clsNone, clsLine, clsRejected, clsUnavailable
  WindowsConsoleInput* = ref object
    handle:pointer
    state:pointer

when NimAgentPlatformWindows:
  {.emit:"""
  #include <windows.h>
  #include <stdlib.h>
  typedef struct {
    WCHAR text[4096];
    int length, overflow;
  } NA_CONSOLE_INPUT;

  static HANDLE na_console_stdin(void) { return GetStdHandle(STD_INPUT_HANDLE); }
  static int na_console_supported(HANDLE h) {
    DWORD mode=0;
    return h && h!=INVALID_HANDLE_VALUE && GetConsoleMode(h,&mode) &&
      (mode&ENABLE_PROCESSED_INPUT) && (mode&ENABLE_LINE_INPUT);
  }
  static int na_console_line(HANDLE h,NA_CONSOLE_INPUT *s,char *out,int cap,int *length) {
    if (!na_console_supported(h)) return 3;
    for (int i=0;i<256;i++) {
      INPUT_RECORD event;
      DWORD available=0,read=0;
      if (!PeekConsoleInputW(h,&event,1,&available)) return 3;
      if (!available) return 0;
      if (!ReadConsoleInputW(h,&event,1,&read) || read!=1) return 3;
      if (event.EventType!=KEY_EVENT || !event.Event.KeyEvent.bKeyDown) continue;
      KEY_EVENT_RECORD key=event.Event.KeyEvent;
      WCHAR c=key.uChar.UnicodeChar;
      if (c==L'\r' || c==L'\n') {
        int n=s->overflow?0:WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,
          s->text,s->length,out,cap,NULL,NULL);
        int valid=!s->overflow && (!s->length || n>0);
        SecureZeroMemory(s,sizeof(*s));
        *length=n;
        return valid?1:2;
      }
      if (c==8) {
        for (int k=0;k<key.wRepeatCount && s->length>0;k++) {
          WCHAR tail=s->text[--s->length];
          s->text[s->length]=0;
          if (tail>=0xDC00 && tail<=0xDFFF && s->length>0 &&
              s->text[s->length-1]>=0xD800 && s->text[s->length-1]<=0xDBFF)
            s->text[--s->length]=0;
        }
      } else if (c>=32 && c!=127) {
        for (int k=0;k<key.wRepeatCount;k++) {
          if (s->length>=4095) { s->overflow=1; break; }
          s->text[s->length++]=c;
        }
      } else if (c!=0) {
        /* Do not silently reinterpret embedded control characters. */
        s->overflow=1;
      }
    }
    return 0;
  }
  static int na_console_discard(HANDLE h,NA_CONSOLE_INPUT *s) {
    SecureZeroMemory(s,sizeof(*s));
    return FlushConsoleInputBuffer(h)!=0;
  }
  static int na_console_partial(NA_CONSOLE_INPUT *s) {
    return s->length>0 || s->overflow;
  }
  static void na_console_free(NA_CONSOLE_INPUT *s) {
    if (s) { SecureZeroMemory(s,sizeof(*s)); free(s); }
  }
  static NA_CONSOLE_INPUT *na_console_alloc(void) {
    return (NA_CONSOLE_INPUT*)calloc(1,sizeof(NA_CONSOLE_INPUT));
  }
  """.}
  proc cStdin():pointer {.importc:"na_console_stdin",nodecl.}
  proc cSupported(h:pointer):cint {.importc:"na_console_supported",nodecl.}
  proc cAlloc():pointer {.importc:"na_console_alloc",nodecl.}
  proc cLine(h,s:pointer,output:pointer,cap:cint,length:ptr cint):cint {.importc:"na_console_line",nodecl.}
  proc cDiscard(h,s:pointer):cint {.importc:"na_console_discard",nodecl.}
  proc cPartial(s:pointer):cint {.importc:"na_console_partial",nodecl.}
  proc cFree(s:pointer) {.importc:"na_console_free",nodecl.}

proc windowsConsoleAvailable*():bool =
  when NimAgentPlatformWindows: cSupported(cStdin())!=0
  else: false

proc openWindowsConsoleInput*(handle:pointer=nil):WindowsConsoleInput =
  new(result)
  when NimAgentPlatformWindows:
    result.handle=if handle==nil: cStdin() else: handle
    if cSupported(result.handle)!=0: result.state=cAlloc()

proc available*(input:WindowsConsoleInput):bool =
  input!=nil and input.state!=nil

proc readConsoleLine*(input:var WindowsConsoleInput,line:var string):ConsoleLineStatus =
  line=""
  when NimAgentPlatformWindows:
    if not input.available(): return clsUnavailable
    var buffer:array[4095,char]
    var length:cint
    result=ConsoleLineStatus(cLine(input.handle,input.state,addr buffer[0],cint(buffer.len),addr length))
    if result==clsLine and length>0:
      line=newString(int(length))
      copyMem(addr line[0],addr buffer[0],int(length))
  else: result=clsUnavailable

proc hasPartialConsoleLine*(input:WindowsConsoleInput):bool =
  when NimAgentPlatformWindows: input.available() and cPartial(input.state)!=0
  else: false

proc discardConsoleInput*(input:var WindowsConsoleInput):bool =
  when NimAgentPlatformWindows: input.available() and cDiscard(input.handle,input.state)!=0
  else: false

proc closeConsoleInput*(input:var WindowsConsoleInput) =
  if input!=nil:
    when NimAgentPlatformWindows: cFree(input.state)
    input.state=nil
    input.handle=nil
  input=nil
