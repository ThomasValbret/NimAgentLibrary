def intersect_span(left, right):
    """Return the common occupied half-open span, or None."""
    start = min(left[0], right[0])
    end = max(left[1], right[1])
    return (start, end) if start < end else None
