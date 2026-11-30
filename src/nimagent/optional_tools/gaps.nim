## Named suspensions and exclusions for optional tools (DEM-6).
## Keeps the need visible without shipping blocked implementations.

const
  SuspendedDocReaderPandoc* =
    "doc_reader PDF/DOCX requires external pandoc binary; MD/text uses stdlib reader."

  SuspendedGmailPythonBridge* =
    "gmail_bridge.py + Google API credentials/token are host/runtime deps; " &
    "SDK exposes ops + injectable GmailBridge only."

  SuspendedSqlDbConnector* =
    "workspaceSql needs db_connector/db_sqlite; deferred — not in Nim stdlib-only SDK surface."

  ExcludedWebSearchScraping* =
    "origine web_search (DuckDuckGo/SearX scrape) excluded; use httpFetchTool (SSRF-safe HTTP) " &
    "or host browser/computer_control for interactive pages."

  ExcludedBrowserAutomation* =
    "browser_automation (xdotool browser shortcuts) excluded as redundant with " &
    "computer_control explicit actions already in NAL builtins."

  ExcludedShellWorkspaceOrigin* =
    "origine workspaceShell with cognitive supervisor excluded; NAL shell tool " &
    "(host authorize + argv/script modes) and workspace_tools are the retained path."

  ExcludedEchoCalculatorTime* =
    "echo/calculator/time already covered by NAL builtins with equal or stronger contracts."

  ExcludedComputerControlRedeploy* =
    "computer_control already shipped in NAL builtins; no re-port from origine."

  ExcludedMcpAgentConnector* =
    "origine connectMcpServer (agent-spawned npx) excluded; host uses nimagent/mcp " &
    "connectMcpStdio + discoverMcpTools with explicit allowlist."

  ExcludedMissionAutonomyEngine* =
    "origine mission_tool/AutonomyEngine excluded; optional mission tools wrap Goal API " &
    "(startGoal/listGoals/cancelGoal) without a second autonomous loop."

  ExcludedCompanionNeuroa* =
    "companion_tool and neuroa_tool belong to Companion dépôt, not this SDK lot."

proc optionalToolGapReasons*(): seq[tuple[id, reason: string]] =
  @[
    ("doc_reader_pandoc", SuspendedDocReaderPandoc),
    ("gmail_python_bridge", SuspendedGmailPythonBridge),
    ("sql_db_connector", SuspendedSqlDbConnector),
    ("web_search_scraping", ExcludedWebSearchScraping),
    ("browser_automation", ExcludedBrowserAutomation),
    ("shell_workspace_origin", ExcludedShellWorkspaceOrigin),
    ("echo_calculator_time", ExcludedEchoCalculatorTime),
    ("computer_control", ExcludedComputerControlRedeploy),
    ("mcp_agent_connector", ExcludedMcpAgentConnector),
    ("mission_autonomy_engine", ExcludedMissionAutonomyEngine),
    ("companion_neuroa", ExcludedCompanionNeuroa)
  ]
