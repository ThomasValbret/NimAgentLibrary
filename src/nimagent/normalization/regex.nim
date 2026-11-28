## Compatibility entry point for one anchored capture between literal delimiters.
import ./normalizer

proc regexEnvelopeRule*(id, version, opening, closing: string, tool = ""): NormalizationRule =
  # The normalizer already checks both boundaries and takes this exact byte slice.
  envelopeRule(id, version, opening, closing, tool)
