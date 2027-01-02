"""Currency values are in cents in every public Python object."""


def parse_cents(raw: str) -> int:
    return round(float(raw.strip()) * 100)


def allocate(total: int, weights) -> list[int]:
    weights = list(weights)
    divisor = sum(weights)
    return [round(total * weight / divisor) for weight in weights]


def as_euros(cents: int) -> str:
    """Machine-oriented presentation used by the legacy JSON reports."""
    whole, part = divmod(abs(cents), 100)
    sign = "-" if cents < 0 else ""
    return f"{sign}{whole}.{part:02d}"
