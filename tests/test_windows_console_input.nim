import std/unittest
import nimagent/utils/platform
import nimagent/cli/windows_console_input

when NimAgentPlatformWindows:
  {.emit:"""
  #include <windows.h>
  static HANDLE na_test_console(int *owned) {
    *owned=0;
    HANDLE h=CreateFileW(L"CONIN$",GENERIC_READ|GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE,
      NULL,OPEN_EXISTING,0,NULL);
    if (h!=INVALID_HANDLE_VALUE) { CloseHandle(h); return NULL; }
    /* A dedicated test process has no attached console in CI. Never
       inject key events into a developer's existing console. */
    if (!AllocConsole()) return NULL;
    *owned=1;
    h=CreateFileW(L"CONIN$",GENERIC_READ|GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE,
      NULL,OPEN_EXISTING,0,NULL);
    if (h==INVALID_HANDLE_VALUE) { FreeConsole(); *owned=0; return NULL; }
    if (!SetConsoleMode(h,ENABLE_PROCESSED_INPUT|ENABLE_LINE_INPUT|ENABLE_ECHO_INPUT)) {
      CloseHandle(h); FreeConsole(); *owned=0; return NULL;
    }
    return h;
  }
  static int na_test_key(HANDLE h,unsigned int value,int repeat) {
    INPUT_RECORD r;
    ZeroMemory(&r,sizeof(r));
    r.EventType=KEY_EVENT;
    r.Event.KeyEvent.bKeyDown=TRUE;
    r.Event.KeyEvent.wRepeatCount=(WORD)repeat;
    r.Event.KeyEvent.uChar.UnicodeChar=(WCHAR)value;
    DWORD written=0;
    return WriteConsoleInputW(h,&r,1,&written) && written==1;
  }
  static void na_test_close(HANDLE h,int owned) {
    if (h) CloseHandle(h);
    if (owned) FreeConsole();
  }
  """.}
  proc testConsole(owned:ptr cint):pointer {.importc:"na_test_console",nodecl.}
  proc key(h:pointer,value:cuint,repeat:cint=1):cint {.importc:"na_test_key",nodecl.}
  proc closeTest(h:pointer,owned:cint) {.importc:"na_test_close",nodecl.}

suite "Native Windows console input":
  test "unsupported redirected input does not advertise an editor":
    when not NimAgentPlatformWindows:
      check not windowsConsoleAvailable()
      var reader=openWindowsConsoleInput()
      var line:string
      check reader.readConsoleLine(line)==clsUnavailable
      reader.closeConsoleInput()

  when NimAgentPlatformWindows:
    test "actual console events assemble only complete lines and discard approval drafts":
      var owned:cint
      let h=testConsole(addr owned)
      if h==nil:
        echo "NOT QUALIFIED: dedicated Windows console unavailable; never inject into an existing console"
        skip()
      else:
        defer: closeTest(h,owned)
        var reader=openWindowsConsoleInput(h)
        defer: reader.closeConsoleInput()
        require reader.available()
        require reader.discardConsoleInput()
        var line:string
        check reader.readConsoleLine(line)==clsNone
        require key(h,cuint(ord('x')))!=0
        check reader.readConsoleLine(line)==clsNone
        check reader.hasPartialConsoleLine()
        require key(h,8)!=0
        require key(h,0xD83D)!=0
        require key(h,0xDE00)!=0
        require key(h,13)!=0
        check reader.readConsoleLine(line)==clsLine
        check line=="\xF0\x9F\x98\x80"
        require key(h,cuint(ord('y')),20)!=0
        check reader.readConsoleLine(line)==clsNone
        check reader.hasPartialConsoleLine()
        require key(h,13)!=0
        require reader.discardConsoleInput()
        check not reader.hasPartialConsoleLine()
        check reader.readConsoleLine(line)==clsNone
        require key(h,cuint(ord('z')),4096)!=0
        require key(h,13)!=0
        check reader.readConsoleLine(line)==clsRejected
        require key(h,cuint(ord('a')))!=0
        require key(h,13)!=0
        check reader.readConsoleLine(line)==clsLine
        check line=="a"
