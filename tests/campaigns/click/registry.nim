## Host-only selection of one frozen consumer.
from ../editor_harnesses/registry import HarnessBuilder
import ./click_exact
import ./click_hashline
import ./click_patch
import ./click_compact
import ./click_declared
import ./click_separate

proc clickHarness*(mode: string): HarnessBuilder =
  case mode
  of "exact": click_exact.construct
  of "hashline": click_hashline.construct
  of "patch": click_patch.construct
  of "compact": click_compact.construct
  of "declared": click_declared.construct
  of "separate": click_separate.construct
  else: raise newException(ValueError, "Unknown Click editor")
