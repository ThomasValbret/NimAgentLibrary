## nimagent - SDK for compiled LLM agents
## ======================================
## Main barrel export - Stable public API with conditional compile-time modules:
## - CLI excluded by default; enable via `-d:withCli` (or `-d:nimagentCli`)
## - Optional compile-time stripping via `-d:nimagentMinimal`, `-d:noRag`, `-d:noSkills`,
##   `-d:noSecurity`, `-d:noWorkspace`, `-d:noBuiltinTools`

# Select gates before any transitive HTTP import.
import nimagent/core/features
export features

# Base types & core configuration
import nimagent/messages
export messages

import nimagent/core/config
export config

# Storage, Session, Context Builder & Compaction
import nimagent/storage/backend
export backend

import nimagent/storage/artifacts
export artifacts

import nimagent/memory/session
export session

import nimagent/memory/basic_memory
export basic_memory

import nimagent/context/compaction
export compaction

import nimagent/context/evidence
export evidence

import nimagent/context/store_contract
export store_contract

import nimagent/context/builder
export builder

import nimagent/context/task_assembler
export task_assembler

when NimAgentWithRag:
  import nimagent/memory/vector_memory
  export vector_memory

# Core modules (security, workspace, runtime, execution) & Agent assembler
import nimagent/core/security
export security

when NimAgentWithWorkspace:
  import nimagent/core/workspace
  export workspace

import nimagent/runtime/journal
export journal

when NimAgentWithUsageCosts:
  import nimagent/runtime/usage_costs
  export usage_costs

import nimagent/runtime/trace
export trace

import nimagent/core/runtime
export runtime

import nimagent/core/execution
export execution

import nimagent/core/procedure
export procedure

import nimagent/core/task_runtime
export task_runtime

import nimagent/core/goal
export goal

import nimagent/core/mission_briefing
export mission_briefing

import nimagent/agent
export agent
import nimagent/composition
export composition

# Generic live context selection uses the existing stores and inference boundary.
import nimagent/context/selection
export selection
import nimagent/context/agent_binding
export agent_binding

import nimagent/runtime/hooks
export hooks

when NimAgentWithSkills:
  import nimagent/skills/skill_manager
  export skill_manager

# High-level opt-in declarations are available through the normal façade;
# importing a module never activates it. Keep stripped/provider-only profiles
# lean and preserve the independently selectable CLI/TUI compile gate.
when not defined(nimagentMinimal) and NimAgentProfile in ["standard", "cli"]:
  import nimagent/cognition
  import nimagent/roles/profiles
  export cognition, profiles
  when NimAgentWithWorkspace:
    import nimagent/recipes
    import nimagent/context/documentary_module
    import nimagent/controls/shell_controls
    import nimagent/tools/shell
    export recipes, documentary_module, shell_controls, shell

when defined(withDelegation) or (not defined(nimagentMinimal) and NimAgentProfile in ["standard", "cli"]):
  import nimagent/delegation
  export delegation

when defined(withDiagnostics):
  import nimagent/diagnostics
  export diagnostics

when NimAgentWithCli:
  import "nimagent/interface/terminal"
  export terminal

# Errors
import nimagent/runtime/errors
export errors

# LLM Providers
import nimagent/providers/base
export base

when NimAgentWithOpenAI:
  import nimagent/providers/openai_compatible
  export openai_compatible

when NimAgentWithAnthropic:
  import nimagent/providers/anthropic
  export anthropic

when NimAgentWithOllama:
  import nimagent/providers/ollama
  export ollama

when NimAgentWithLMStudio:
  import nimagent/providers/lmstudio
  export lmstudio

when NimAgentWithLlamaCpp:
  import nimagent/providers/llamacpp
  export llamacpp

when NimAgentWithGemini:
  import nimagent/providers/gemini
  export gemini

# Tools & Macros
import nimagent/tools/registry
export registry

import nimagent/tools/macros
export macros

import nimagent/tools/permissions
export permissions

when NimAgentWithBuiltinTools:
  import nimagent/tools/builtin
  export builtin

# JSON Schema Validation & Typed Schemas
import nimagent/validation/json_schema
export json_schema

# Compatibility utilities
import nimagent/utils/async_compat
export async_compat

import nimagent/utils/json_compat
export json_compat

when not NimAgentNoNetwork:
  import nimagent/utils/http_compat
  export http_compat

when defined(withRemote):
  import nimagent/remote
  export remote
