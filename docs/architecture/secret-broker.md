# Optional host credential broker (first increment)

Explicit import: `nimagent/secrets/broker`. The library's standard agent,
provider and UI modules do not import or instantiate it. This increment is a
synchronous host-owned use-site boundary, not a general credential store.

A host registers a symbolic reference, exact session/provider/operation/destination
scope, monotonic TTL, use count, trusted source callback and fixed trusted consumer.
The consumer is bound at registration. The use site supplies a scope derived from
trusted host state, never from unvalidated model arguments. The source can obtain
a value from a host credential service. No plaintext is returned by useSecret;
only a fixed enum status is returned. A refused scope does not resolve a source.
An admitted attempt consumes one use before any callback, including on failure.
Revocation and expiry are checked again after source resolution. Revocation does
not retract an already-started outbound effect. Use one serialized owner; this
module does not support concurrent threads. No default grants or global substitution.

The callback is trusted native code and must not echo credentials to model-visible
results, traces, exceptions, arbitrary command arguments, or unrelated destinations.
The broker does not persist secrets, serialize the callbacks, perform encryption,
or provide a universal redaction guarantee. Existing provider API keys are unchanged.
The local buffer clear is best effort only. Callback/transport/OS copies remain
outside the guarantee. No credential should appear in the reference name itself.

Next increments: dedicated local no-echo terminal input (not ordinary control
arguments), explicit capability metadata and adapter integration; OS credential
store or authenticated encryption with independent runtime key. No /secret command
is exposed yet. Qualification must cover actual terminal restoration, connector
destination binding and secret-canary absence in durable data before enabling it.
