def basket_total(rows):
    """Return the merchandise total in cents for (unit_price, quantity) rows."""
    return sum(unit_price for unit_price, quantity in rows)
