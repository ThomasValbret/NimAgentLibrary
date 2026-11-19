## Config-only probe for full-journey API requirements; no network call on success.
import std/options
import nimagent
import ./journey_api_provider

let provider = requireApiJourneyProvider("probe")
let temp =
  if provider.options.temperature.isSome: $provider.options.temperature.get()
  else: "(unset)"
echo "API_JOURNEY_PROVIDER_OK model=", provider.resolvedModel(), " temperature=", temp
