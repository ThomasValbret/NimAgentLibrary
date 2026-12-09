## Independent, bounded acceptance for a Markdown draft in a candidate snapshot.
## Structural checks are not a semantic/linguistic quality judgment.
import std/[os, strutils]
import ./[candidate, goal_verifier]
import ../core/[goal, runtime]

type
  DraftSection* = object
    heading*: string ## Exact ATX heading, e.g. "## Findings".
    minWords*: int   ## Whitespace-delimited body words, excluding headings and fenced code.

  MarkdownDraftSpec* = object
    path*: string
    sections*: seq[DraftSection] ## Unique mandatory headings in this order.
    minWords*: int
    maxBytes*: int ## Explicit bound; maximum 4 MiB.
    forbiddenLiterals*: seq[string] ## Optional, case-sensitive placeholders.

  DraftReview* = proc(text:string):GoalCheckOutcome {.closure.}
    ## Trusted independent host review, optional, not an automatic model judge.

proc atxLevel(line:string):int =
  var n=0
  while n<line.len and line[n]=='#': inc n
  if n in 1..6 and n<line.len and line[n]==' ': n else: 0

proc validateDraftSpec(spec:MarkdownDraftSpec) =
  if spec.path.len==0 or not spec.path.endsWith(".md") or '\\' in spec.path or
      ':' in spec.path or spec.path.isAbsolute():
    raise newException(ValueError,"Draft path must be a relative Markdown path")
  for part in spec.path.split('/'):
    if part in ["",".",".."] or part.toLowerAscii()==".git":
      raise newException(ValueError,"Invalid draft path component")
    for ch in part:
      if ch < ' ' or ch=='\x7f': raise newException(ValueError,"Invalid draft path component")
  if spec.maxBytes<=0 or spec.maxBytes>4*1024*1024 or spec.minWords<0 or spec.sections.len==0:
    raise newException(ValueError,"Explicit bounded draft specification required")
  var headings:seq[string]
  for section in spec.sections:
    if section.heading.atxLevel()==0 or section.heading.strip()!=section.heading or
        '\n' in section.heading or '\r' in section.heading or
        section.heading in headings or section.minWords<0:
      raise newException(ValueError,"Invalid or duplicate required ATX heading")
    headings.add(section.heading)
  for marker in spec.forbiddenLiterals:
    if marker.len==0: raise newException(ValueError,"Empty forbidden draft literal")

proc checkMarkdownDraft*(text:string,spec:MarkdownDraftSpec):GoalCheckOutcome =
  ## A small ATX-heading contract, not a CommonMark renderer.
  validateDraftSpec(spec)
  if text.len>spec.maxBytes: return GoalCheckOutcome(detail:"draft_too_large")
  for marker in spec.forbiddenLiterals:
    if marker in text: return GoalCheckOutcome(detail:"draft_contains_forbidden_literal")
  var active= -1
  var nextSection=0
  var counts=newSeq[int](spec.sections.len)
  var total=0
  var fence:char='\0'
  var fenceLength=0
  for raw in text.splitLines():
    let line=raw.strip()
    let indent=raw.len-raw.strip(leading=true,trailing=false).len
    if indent<=3 and line.len>=3 and line[0] in ['`','~']:
      var n=0
      while n<line.len and line[n]==line[0]: inc n
      if n>=3:
        if fence=='\0':
          fence=line[0]
          fenceLength=n
          continue
        elif fence==line[0] and n>=fenceLength and line[n..^1].strip().len==0:
          fence='\0'
          continue
    if fence!='\0': continue
    if indent>=4: continue # indented code cannot satisfy narrative coverage
    let level=line.atxLevel()
    if level>0:
      if active>=0 and level<=spec.sections[active].heading.atxLevel(): active= -1
      for i,section in spec.sections:
        if line==section.heading:
          if i!=nextSection:
            return GoalCheckOutcome(detail:"draft_section_out_of_order_or_repeated: " & $(i+1))
          active=i
          inc nextSection
          break
      continue
    let words=line.splitWhitespace().len
    total+=words
    if active>=0: counts[active]+=words
  if fence!='\0': return GoalCheckOutcome(detail:"draft_unclosed_fence")
  if nextSection!=spec.sections.len:
    return GoalCheckOutcome(detail:"draft_missing_section: " & $(nextSection+1))
  for i,section in spec.sections:
    if counts[i]<section.minWords:
      return GoalCheckOutcome(detail:"draft_section_too_short: " & $(i+1))
  if total<spec.minWords: return GoalCheckOutcome(detail:"draft_too_short")
  GoalCheckOutcome(passed:true,detail:"Markdown structural contract passed")

proc markdownGoalVerifier*(c:CandidateWorkspace,spec:MarkdownDraftSpec,
    review:DraftReview=nil):GoalVerifier =
  ## The independent check reads the projected candidate, never the agent's answer.
  ## Missing/short sections allow goal revision; unavailable integrity suspends it.
  validateDraftSpec(spec)
  let fixed=spec
  result=candidateGoalVerifier(c,"markdown-draft",proc(projection:string):GoalCheckOutcome =
    var path=projection
    for part in fixed.path.split('/'):
      path=path/part
      if symlinkExists(path):
        return GoalCheckOutcome(unverifiable:true,detail:"Draft path is not a regular projection")
    if not fileExists(path): return GoalCheckOutcome(detail:"draft_missing_file")
    if getFileInfo(path,followSymlink=false).kind!=pcFile:
      return GoalCheckOutcome(unverifiable:true,detail:"Draft is not a regular file")
    if getFileSize(path)>int64(fixed.maxBytes):
      return GoalCheckOutcome(detail:"draft_too_large")
    let text=readFile(path)
    let structural=checkMarkdownDraft(text,fixed)
    if not structural.passed or review==nil: return structural
    review(text))
