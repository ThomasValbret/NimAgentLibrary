## Config-only probe for full-journey API requirements; no network call on success.
import nimagent
import ./journey_api_provider

let provider = requireApiJourneyProvider("probe")
echo "API_JOURNEY_PROVIDER_OK model=", provider.resolvedModel()
