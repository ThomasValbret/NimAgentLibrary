# Tool effect coverage

Every native dispatch is classified as read-only, verified or opaque. The strict profile denies opaque effects. Compatibility mode keeps legacy successful calls working, but a durable return receipt is not a verified effect. An opaque exception after durable intent remains pending and blocks subsequent invocations, including after reopening. No automatic replay. Historical records remain readable. A destination-specific probe is necessary for independent confirmation; arbitrary shell commands and third-party integrations cannot be generically certified. Construction manifests expose classification and invocation-context support. The raw trusted host API remains outside governed dispatch.

Qualification: tests in test_journal_and_trace.nim cover conservative classification, opaque receipts, ambiguous errors and restart.

The POSIX test starts a separate executable and terminates it with _exit(41) at five boundaries: durable intent, native effect before return, recorded receipt, confirmed proof and completed action. The parent reopens the same store and checks the stable invocation key, independent evidence, pending/complete status, effect count and refusal to replay. It qualifies process death, not host power loss or remote service durability.
