# Optional scoped credential HTTP and OpenAI-compatible provider

Explicit imports: `nimagent/secrets/scoped_http` and
`nimagent/providers/scoped_openai`. Neither is implicitly installed by the
standard agent constructor or the interfaces. This increment supports
non-streamed JSON chat and separately granted JSON embeddings. Existing
provider constructors are unchanged. No Python or new crypto dependency.

A host registers a fixed bearer-authenticated JSON POST binding with an
existing broker, reference, exact session/provider/operation/destination,
TTL, use count and source. An encrypted envelope source from the previous
lot is supported. HTTPS is required except explicitly allowed literal
127.0.0.1 HTTP for local endpoints and tests. The destination must be
absolute and final, without userinfo, query or fragment. No redirects,
automatic retries, implicit model discovery or fallback to plaintext keys.
One admitted attempt consumes one grant use, even if a subsequent POST
reservation or network operation fails.

`postScopedJson` is a host-only connector, not an LLM tool. It uses the
existing HTTP compatibility layer, POST reservation and metadata-only
attempt observer. The broker consumer is fixed on registration and deposits
a token in a private temporary slot; the token is then used in the
Authorization header only. The slot is emptied before awaiting the transport.
The token is never returned, stored on the provider or inserted into JSON.
Request/response bodies containing the literal credential (including decoded
JSON string fields) are refused. HTTP error bodies are never exposed. The
raw exchange capture hook is deliberately suppressed per call, rather than
globally disabled; attempt metadata and model usage in the accepted response
remain available. This is not a DLP guarantee against arbitrary encodings,
a malicious authorized endpoint or native host code. JSON body size is
checked after HTTP buffering; this is not a bounded streaming reader.

The Agent stamps a per-request hostSessionId from its actual session, including
when attempt observation is disabled. The scoped provider refuses missing or
foreign identity, positive retry count and unbounded timeout. Direct host
calls must supply the trusted session ID explicitly in GenerationOptions;
this is not a security boundary against arbitrary trusted host code. Model
selection and endpoints are fixed; same-selection copies share the grant
rather than renewing its quota. The optional embedding binding must be a
separate reference and operation for the same session. Streaming is explicitly
unsupported; no /models probe is issued. Normal nonstream cancellation is
checked before and after the network future, not claimed to abort a blocked
HTTP operation. The host configures model context capacity and persistence.

## Assembly sketch

Create a Session, then a SecretScope with its sessionId, provider
ScopedOpenAIFamily, operation "chat", and exact HTTPS Chat Completions URL.
Provision the credential using encryptedSecretModule, and create its
envelopeSource with the same scope/reference. Register it by calling
newScopedSecretHttp(broker, reference, scope, ttlSeconds, maxUses, source).
Pass that binding to newScopedOpenAIProvider(binding, model, contextTokens),
and construct the existing Agent with that session and provider. Attach the
enrollment module only if interactive entry is required. No grant is created
by the enrollment itself. The application owns the credential storage and
key provisioning. Do not expose the source or binding as a model tool.

## Qualification

tests/test_scoped_secret_http.nim drives a real loopback HTTP server from the
normal Agent path after synthetic dedicated enrollment into encrypted files.
It checks bearer header, body exclusion, accepted usage and embeddings,
foreign session/destination, retries, revocation, redirection, echoed errors,
escaped echo in successful response, capture suppression, POST accounting and
canary absence in session/journal/storage files. All fixtures are synthetic
and the tests require no paid inference or Python. Real terminal no-echo was
covered in #150; this test injects a host reader, not a live terminal. Native
SSE, other provider protocols, model discovery grants and live HTTPS endpoint
qualification remain separate work.
