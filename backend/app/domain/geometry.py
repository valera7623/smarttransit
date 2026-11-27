import math

EARTH_RADIUS_M = 6_371_000.0


def haversine(a: tuple[float, float], b: tuple[float, float]) -> float:
    """Расстояние между точками (lat, lon) в метрах."""
    lat1, lon1 = a
    lat2, lon2 = b
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlmb = math.radians(lon2 - lon1)
    h = math.sin(dphi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlmb / 2) ** 2
    return 2 * EARTH_RADIUS_M * math.asin(min(1.0, math.sqrt(h)))


def bearing_deg(a: tuple[float, float], b: tuple[float, float]) -> float:
    """Азимут от a к b, градусы по часовой от севера."""
    lat1, lon1 = math.radians(a[0]), math.radians(a[1])
    lat2, lon2 = math.radians(b[0]), math.radians(b[1])
    dlmb = lon2 - lon1
    y = math.sin(dlmb) * math.cos(lat2)
    x = math.cos(lat1) * math.sin(lat2) - math.sin(lat1) * math.cos(lat2) * math.cos(dlmb)
    return (math.degrees(math.atan2(y, x)) + 360.0) % 360.0


def cumulative_distances(points: list[tuple[float, float]]) -> list[float]:
    cumulative = [0.0]
    for start, end in zip(points, points[1:]):
        cumulative.append(cumulative[-1] + haversine(start, end))
    return cumulative


def point_at(
    points: list[tuple[float, float]],
    cumulative_m: list[float],
    distance_m: float,
) -> tuple[float, float, float]:
    """Точка и азимут на ломаной. Возвращает lat, lon, bearing."""
    if not points:
        raise ValueError("пустая геометрия")
    if len(points) == 1:
        return points[0][0], points[0][1], 0.0
    if distance_m <= 0:
        return points[0][0], points[0][1], bearing_deg(points[0], points[1])
    if distance_m >= cumulative_m[-1]:
        return points[-1][0], points[-1][1], bearing_deg(points[-2], points[-1])
    for index in range(1, len(cumulative_m)):
        if cumulative_m[index] < distance_m:
            continue
        start = cumulative_m[index - 1]
        span = cumulative_m[index] - start
        ratio = 0.0 if span <= 0 else (distance_m - start) / span
        lat = points[index - 1][0] + (points[index][0] - points[index - 1][0]) * ratio
        lon = points[index - 1][1] + (points[index][1] - points[index - 1][1]) * ratio
        return lat, lon, bearing_deg(points[index - 1], points[index])
    lat, lon = points[-1]
    return lat, lon, 0.0
