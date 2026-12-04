# Tool effect coverage

Every native dispatch is classified as read-only, verified or opaque. The strict profile denies opaque effects. Compatibility mode keeps legacy successful calls working, but a durable return receipt is not a verified effect. An opaque exception after durable intent remains pending and blocks subsequent invocations, including after reopening. No automatic replay. Historical records remain readable. A destination-specific probe is necessary for independent confirmation; arbitrary shell commands and third-party integrations cannot be generically certified. Construction manifests expose classification and invocation-context support. The raw trusted host API remains outside governed dispatch.

Qualification: tests in test_journal_and_trace.nim cover conservative classification, opaque receipts, ambiguous errors and restart.
