"""Shared by the sensor panel and the waybar performance module, so both read and colour alike."""

SAMPLE_SECONDS = 1.0
EDGE_LIMIT, JUNCTION_LIMIT = 100, 110  # when amdgpu has no temp*_crit
SHARE_MARKS = (95, 85)  # memory and disk: (red from, orange from), in percent
BUSY_FROM = 85  # CPU / GPU usage is marked from here, never as a warning


def celsius(millidegrees):
    return None if millidegrees is None else round(millidegrees / 1000)


def busy_percent(total, idle):
    """Load from the growth of the total and idle jiffies, or None."""
    return min(max(round(100 * (total - idle) / total), 0), 100) if total > 0 else None


def limit_marks(limit):
    """(red from, orange from): 95 % and 85 % of a temperature limit."""
    return (limit * 95 + 50) // 100, (limit * 85 + 50) // 100


def state_of(value, marks):
    hot, warm = marks
    return "hot" if value >= hot else "warm" if value >= warm else "normal"


def usage_state(value):
    return "busy" if value >= BUSY_FROM else None


def liquid_state(value):
    return "hot" if value > 45 else "warm" if value >= 35 else "normal"


def mix(a, b, amount):
    return tuple(round(x + (y - x) * amount) for x, y in zip(a, b))


def luminance(colour):
    linear = [
        c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
        for c in (v / 255 for v in colour)
    ]
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]


def contrast(a, b):
    low, high = sorted((luminance(a), luminance(b)))
    return (high + 0.05) / (low + 0.05)


def rgb(colour):
    return tuple(bytes.fromhex(colour.lstrip("#")))


def status_colours(ok, warn, hot, busy, background):
    """base0B / base09 / base08 / base0E, shaded towards black or white until readable on base00."""
    target = max(((0, 0, 0), (255, 255, 255)), key=lambda colour: contrast(colour, background))

    def shade(colour):
        for step in range(11):
            candidate = mix(colour, target, step / 10)
            if contrast(candidate, background) >= 4.5:
                break
        return candidate

    return {"normal": shade(ok), "warm": shade(warn), "hot": shade(hot), "busy": shade(busy)}
