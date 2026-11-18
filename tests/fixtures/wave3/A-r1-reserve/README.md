# Retry timing policy

Retries use bounded exponential backoff with no jitter. The first retry has
zero-based attempt index 0. Its delay is initial_delay_ms * 2**attempt_index,
clamped to ceiling_ms. Inputs are non-negative integers and delays are in
milliseconds.
