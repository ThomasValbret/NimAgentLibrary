## Background job kinds, statuses and permission sets.
## Adapted from origine assistant/background_jobs.nim (stdlib only).
type
  BackgroundJobKind* = enum
    bjkProjectRescan
    bjkInvalidateStaleViews
    bjkBuildProjectRag
    bjkGenerateArchitectureReport
    bjkExportMissionTrace

  BackgroundJobStatus* = enum
    bjsQueued
    bjsRunning
    bjsInterrupted
    bjsCompleted
    bjsFailed
    bjsCancelled
    bjsBlockedByPolicy

  BackgroundJobPermission* = enum
    bjpReadProject
    bjpReadTrace
    bjpWriteLocalReport
    bjpUseProvider

  BackgroundJob* = object
    id*: string
    kind*: BackgroundJobKind
    sessionId*: string
    createdAt*: string
    startedAt*: string
    finishedAt*: string
    status*: BackgroundJobStatus
    maxSteps*: int
    permissions*: set[BackgroundJobPermission]
    warnings*: seq[string]
    resultSummary*: string
    ignoredPayloadFields*: seq[string]
    policyDecision*: string
    projectBoundaryChecked*: bool
    readOnly*: bool
    promotionAttempted*: bool
    approvalCreated*: bool
    runCommandAttempted*: bool
    modelSuitabilityChecked*: bool

  BackgroundJobValidationResult* = object
    valid*: bool
    error*: string
    kind*: BackgroundJobKind
    ignoredFields*: seq[string]

proc getPermissionsForKind*(kind: BackgroundJobKind): set[BackgroundJobPermission] =
  case kind
  of bjkProjectRescan, bjkInvalidateStaleViews:
    {bjpReadProject}
  of bjkBuildProjectRag:
    {bjpReadProject, bjpUseProvider}
  of bjkGenerateArchitectureReport:
    {bjpReadProject, bjpUseProvider, bjpWriteLocalReport}
  of bjkExportMissionTrace:
    {bjpReadTrace, bjpWriteLocalReport}

proc isSafeJob*(kind: BackgroundJobKind): bool =
  ## All SDK-defined kinds are safe read-only or local-report operations.
  discard kind
  true
