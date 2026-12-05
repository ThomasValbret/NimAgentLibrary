## Dedicated synchronous local terminal input. Never uses linenoise, stdin
## stdio buffering, ordinary command dispatch, history or the active-run inbox.
import ../utils/platform
import ../controls/declarations

when NimAgentPlatformPosix or NimAgentPlatformWindows:
  {.emit:"""
  #include <stdio.h>
  #include <string.h>
  static void na_secret_clear(void *p, size_t n) {
    volatile unsigned char *v=(volatile unsigned char *)p;
    while(n--) *v++=0;
  }
  """.}
  when NimAgentPlatformPosix:
    {.emit:"""
    #include <unistd.h>
    #include <termios.h>
    #include <errno.h>
    static int na_read_secret(char *out, int cap, int *length) {
      struct termios saved, hidden, actual;
      int fd=STDIN_FILENO, n=0, status=1, overflow=0;
      unsigned char c=0;
      *length=0;
      if (!isatty(fd) || !isatty(STDERR_FILENO) || tcgetattr(fd,&saved)) return 0;
      hidden=saved;
      hidden.c_lflag &= ~(ECHO|ECHONL|ICANON|ISIG|IEXTEN);
      hidden.c_iflag &= ~(IXON|IXOFF|ISTRIP|INLCR|IGNCR);
      hidden.c_iflag |= ICRNL;
      hidden.c_cc[VMIN]=1; hidden.c_cc[VTIME]=0;
      if (tcsetattr(fd,TCSAFLUSH,&hidden)) return 0;
      /* POSIX permits successful tcsetattr with only some flags applied. */
      int safe=tcgetattr(fd,&actual)==0 &&
        !(actual.c_lflag&(ECHO|ECHONL|ICANON|ISIG|IEXTEN)) &&
        actual.c_cc[VMIN]==1 && actual.c_cc[VTIME]==0;
      if (safe && fputs("Secure input (hidden; Enter submits, Esc/Ctrl-C cancels): ",stderr)>=0 &&
          fflush(stderr)==0) {
        for (;;) {
          ssize_t count=read(fd,&c,1);
          if (count!=1) break;
          if (c==3 || c==4 || c==27) break;
          if (c==10 || c==13) { if(n>0 && !overflow) status=2; break; }
          if (c==8 || c==127) {
            if(n>0) {
              do { unsigned char tail=(unsigned char)out[--n]; out[n]=0;
                if((tail&0xC0)!=0x80) break;
              } while(n>0);
            }
          } else if (c>=32) {
            if(n==cap) overflow=1; else out[n++]=(char)c;
          } else overflow=1;
        }
      }
      na_secret_clear(&c,sizeof(c));
      /* Discard paste tails, partial lines and all pending input before echo. */
      int restored;
      do { restored=tcsetattr(fd,TCSAFLUSH,&saved); } while(restored && errno==EINTR);
      if(restored || tcgetattr(fd,&actual) ||
          actual.c_iflag!=saved.c_iflag || actual.c_oflag!=saved.c_oflag ||
          actual.c_cflag!=saved.c_cflag || actual.c_lflag!=saved.c_lflag ||
          memcmp(actual.c_cc,saved.c_cc,sizeof(saved.c_cc))) status=3;
      else if(!safe) status=0;
      fputs("\n",stderr); fflush(stderr);
      if(status==2) *length=n; else na_secret_clear(out,(size_t)cap);
      return status;
    }
    """.}
  elif NimAgentPlatformWindows:
    {.emit:"""
    #include <windows.h>
    static int na_read_secret(char *out, int cap, int *length) {
      HANDLE h=GetStdHandle(STD_INPUT_HANDLE), e=GetStdHandle(STD_ERROR_HANDLE);
      DWORD saved=0, emode=0, count=0, actual=0;
      WCHAR text[4096];
      INPUT_RECORD event;
      int n=0,status=1,overflow=0,bytes=0;
      *length=0;
      if(!h || h==INVALID_HANDLE_VALUE || !e || e==INVALID_HANDLE_VALUE ||
          !GetConsoleMode(h,&saved) || !GetConsoleMode(e,&emode)) return 0;
      if(!SetConsoleMode(h,saved&~(ENABLE_ECHO_INPUT|ENABLE_LINE_INPUT|ENABLE_PROCESSED_INPUT))) return 0;
      int safe=GetConsoleMode(h,&actual) &&
        !(actual&(ENABLE_ECHO_INPUT|ENABLE_LINE_INPUT|ENABLE_PROCESSED_INPUT));
      if(safe && FlushConsoleInputBuffer(h) &&
          fputs("Secure input (hidden; Enter submits, Esc/Ctrl-C cancels): ",stderr)>=0 &&
          fflush(stderr)==0) {
        for(;;) {
          if(!ReadConsoleInputW(h,&event,1,&count) || count!=1) break;
          if(event.EventType!=KEY_EVENT || !event.Event.KeyEvent.bKeyDown) continue;
          KEY_EVENT_RECORD key=event.Event.KeyEvent;
          WCHAR c=key.uChar.UnicodeChar;
          if(c==3 || c==4 || c==26 || c==27 || key.wVirtualKeyCode==VK_ESCAPE ||
              (key.wVirtualKeyCode=='C' && (key.dwControlKeyState&(LEFT_CTRL_PRESSED|RIGHT_CTRL_PRESSED)))) break;
          if(c==13 || c==10) {
            if(n>0 && !overflow) {
              bytes=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,text,n,out,cap,NULL,NULL);
              if(bytes>0) status=2;
            }
            break;
          }
          if(c==8) {
            for(int i=0;i<key.wRepeatCount && n>0;i++) {
              WCHAR tail=text[--n]; text[n]=0;
              if(tail>=0xDC00 && tail<=0xDFFF && n>0 &&
                  text[n-1]>=0xD800 && text[n-1]<=0xDBFF) text[--n]=0;
            }
          } else if(c>=32 && c!=127) {
            for(int i=0;i<key.wRepeatCount;i++) {
              if(n==4096) {overflow=1;break;} text[n++]=c;
            }
          } else if(c!=0) overflow=1;
          na_secret_clear(&key,sizeof(key));
        }
      }
      na_secret_clear(text,sizeof(text));
      na_secret_clear(&event,sizeof(event));
      int flushed=FlushConsoleInputBuffer(h)!=0;
      if(!SetConsoleMode(h,saved) || !flushed || !GetConsoleMode(h,&actual) || actual!=saved) status=3;
      else if(!safe) status=0;
      fputs("\n",stderr); fflush(stderr);
      if(status==2) *length=bytes; else na_secret_clear(out,(size_t)cap);
      return status;
    }
    """.}
  proc nativeSecretRead(output: pointer, cap: cint, length: ptr cint): cint {.importc:"na_read_secret",nodecl.}
  proc nativeClear(output: pointer, length: csize_t) {.importc:"na_secret_clear",nodecl.}
  var secureReaderActive: bool

proc readSecureTerminal*(value: var string): SecureInputStatus =
  clearSecureInput(value)
  when NimAgentPlatformPosix or NimAgentPlatformWindows:
    if secureReaderActive: return sisUnavailable
    secureReaderActive=true
    var buffer: array[4096,char]
    defer:
      nativeClear(addr buffer[0],csize_t(buffer.len))
      secureReaderActive=false
    var length: cint
    result=SecureInputStatus(nativeSecretRead(addr buffer[0],cint(buffer.len),addr length))
    if result==sisAccepted:
      if length<=0 or int(length)>buffer.len: return sisUnsafe
      value=newString(int(length))
      copyMem(addr value[0],addr buffer[0],int(length))
  else:
    result=sisUnavailable
