# Reservation-window utility

The module under project works with half-open integer spans [start, end).
intersect_span returns the common occupied span, or None when it has no length.
Input spans are ordered pairs with start <= end.
