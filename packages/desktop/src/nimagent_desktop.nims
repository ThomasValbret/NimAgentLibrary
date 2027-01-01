# The operator package can be built independently, or as a matching companion.
switch("define", "ssl")
when not defined(nimagentBundle):
  switch("define", "nimagentRelay")
when defined(windows):
  switch("define", "sslVersion=3-x64")
  switch("passL", "-Wl,--subsystem,windows")
  let sdk = getEnv("NIMAGENT_WEBVIEW2")
  if sdk.len > 0:
    switch("passC", "-I\"" & sdk & "/build/native/include" & "\"")
