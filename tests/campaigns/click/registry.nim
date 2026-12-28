## Host-only selection of one frozen consumer.
from ../editor_harnesses/registry import HarnessBuilder
import ./click_exact
import ./click_hashline
import ./click_patch
import ./click_compact
import ./click_declared
import ./click_separate

import ./paired_hashline
import ./paired_hashline_inline
import ./paired_compact
import ./paired_compact_inline
import ./paired_exact
import ./paired_patch
import ./paired_declared
import ./paired_separate
import ./paired_exact_retry
import ./paired_compact_inline_retry
import ./paired_exact_reserve
import ./paired_compact_inline_reserve
import ./paired_exact_window
import ./paired_compact_inline_window

proc clickHarness*(mode, source: string): HarnessBuilder =
  if source == "paired_" & mode:
    case mode
    of "hashline": return paired_hashline.construct
    of "hashline_inline": return paired_hashline_inline.construct
    of "compact": return paired_compact.construct
    of "compact_inline": return paired_compact_inline.construct
    of "exact": return paired_exact.construct
    of "exact_retry": return paired_exact_retry.construct
    of "exact_reserve": return paired_exact_reserve.construct
    of "exact_window": return paired_exact_window.construct
    of "compact_inline_window": return paired_compact_inline_window.construct
    of "compact_inline_reserve": return paired_compact_inline_reserve.construct
    of "compact_inline_retry": return paired_compact_inline_retry.construct
    of "patch": return paired_patch.construct
    of "declared": return paired_declared.construct
    of "separate": return paired_separate.construct
    else: raise newException(ValueError, "Unknown paired editor")
  if source != "click_" & mode: raise newException(ValueError, "Unknown Click consumer")
  case mode
  of "exact": click_exact.construct
  of "hashline": click_hashline.construct
  of "patch": click_patch.construct
  of "compact": click_compact.construct
  of "declared": click_declared.construct
  of "separate": click_separate.construct
  else: raise newException(ValueError, "Unknown Click editor")
