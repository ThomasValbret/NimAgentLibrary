def delay_for_retry(attempt_index, initial_delay_ms, ceiling_ms):
    """Return the bounded delay for a zero-based retry attempt, in milliseconds."""
    return min(initial_delay_ms * (attempt_index + 1), ceiling_ms)
