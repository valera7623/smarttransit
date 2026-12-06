from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field

from app.core.freshness import Freshness


class FreshnessPolicyOut(BaseModel):
    fresh_below_seconds: int
    delayed_below_seconds: int
    stale_below_seconds: int
    ghost_until_seconds: int


class MapCenter(BaseModel):
    lat: float
    lon: float


class CityOut(BaseModel):
    id: str
    name: str
    kind: str
    center: MapCenter
    attribution: str


class ScheduleStatusOut(BaseModel):
    state: Literal["absent", "loading", "partial", "ready"]
    calls: int = 0
    stops: int = 0
    # Сколько строк stop_times уже разобрано. 0, если импорт ещё не писал прогресс.
    rows: int = 0
    message: str = ""
    # Пустые поля не меняют старый контракт: клиент может их не читать.
    last_error: str | None = None
    last_progress_at: datetime | None = None
    batches_done: int = 0
    batches_total: int | None = None


class MetaOut(BaseModel):
    server_time: datetime
    freshness: FreshnessPolicyOut
    feed: str
    city: str
    city_id: str = "spb"
    center: MapCenter
    attribution: str
    data_source_name: str = ""
    data_source_url: str = ""
    data_license: str = ""
    data_attribution_text: str = ""
    cities: list[CityOut] = Field(default_factory=list)


class FeedStatusOut(BaseModel):
    server_time: datetime
    vehicles_total: int
    vehicles_online: int
    age_mean_seconds: float | None = None
    age_median_seconds: float | None = None
    routes_total: int
    routes_live: int
    routes_live_percent: int
    level: Literal["fresh", "delayed", "stale", "lost", "offline"]
    degraded: bool = False
    message: str | None = None
    # Массовое пропадание машин. Это не то же самое, что обычная задержка фида.
    notice: str | None = None


class VehicleOut(BaseModel):
    id: str
    route_id: int
    route_short_name: str
    headsign: str
    transport_type: str
    color: str
    lat: float
    lon: float
    bearing: float
    speed_mps: float
    direction: int
    distance_along_m: float
    next_stop_id: int | None = None
    next_stop_name: str | None = None
    dwelling: bool = False
    dwell_seconds_left: int = 0
    observed_at: datetime
    age_seconds: float
    freshness: Freshness
    ghost: bool = False
    # Намеренный обрыв в демо-симуляторе, чтобы состояние было узнаваемым.
    telemetry_gap: bool = False


class VehicleSnapshot(BaseModel):
    type: Literal["snapshot"] = "snapshot"
    server_time: datetime
    generated_at: datetime
    degraded: bool = False
    message: str | None = None
    vehicles: list[VehicleOut] = Field(default_factory=list)
    feed: FeedStatusOut | None = None
    data_source_name: str = ""
    data_source_url: str = ""
    data_license: str = ""
    data_attribution_text: str = ""


class Heartbeat(BaseModel):
    type: Literal["heartbeat"] = "heartbeat"
    server_time: datetime
    data_source_name: str = ""
    data_source_url: str = ""
    data_license: str = ""
    data_attribution_text: str = ""


class ArrivalOut(BaseModel):
    route_id: int
    route_short_name: str
    headsign: str
    transport_type: str
    color: str
    vehicle_id: str | None = None
    eta_seconds: int | None = None
    uncertainty_seconds: int = 0
    freshness: Freshness
    observed_at: datetime | None = None
    reliable: bool
    dwelling: bool = False
    message: str | None = None
    # schedule — время из GTFS, а не прогноз по живой машине.
    source: Literal["realtime", "schedule"] = "realtime"


class StopOut(BaseModel):
    id: int
    name: str
    code: str
    lat: float
    lon: float
    distance_m: float | None = None
    arrivals: list[ArrivalOut]
    # Только у избранного. У ближайших остановок поля нет в данных, поэтому null.
    version: int | None = None


class StopBrief(BaseModel):
    id: int
    name: str
    lat: float
    lon: float


class ShapePoint(BaseModel):
    lat: float
    lon: float


class RouteOut(BaseModel):
    id: int
    short_name: str
    long_name: str
    transport_type: str
    color: str
    stops: list[StopBrief]
    shape: list[ShapePoint] = Field(default_factory=list)


class FavoriteChange(BaseModel):
    stop_id: int
    favorite: bool


class TripLegOut(BaseModel):
    mode: Literal["walk", "ride"]
    duration_seconds: int
    distance_m: int
    instruction: str
    route_id: int | None = None
    route_short_name: str | None = None
    color: str | None = None
    transport_type: str | None = None
    from_stop_id: int | None = None
    from_stop_name: str | None = None
    to_stop_id: int | None = None
    to_stop_name: str | None = None
    path: list[MapCenter]
    # False, когда пеший участок заменён реальным маршрутом OSRM.
    approximate: bool = True


class ItineraryOut(BaseModel):
    duration_seconds: int
    walk_seconds: int
    ride_seconds: int
    transfers: int
    legs: list[TripLegOut]
    label: str = ""
    reliability: int = 80
    note: str = ""


class TripRequest(BaseModel):
    origin_lat: float
    origin_lon: float
    dest_lat: float
    dest_lon: float
    origin_stop_id: int | None = None
    dest_stop_id: int | None = None


class AuthRequest(BaseModel):
    email: str
    password: str
    name: str | None = None


class AuthResponse(BaseModel):
    token: str
    user_id: int
    email: str
    name: str
    email_verified: bool = False
    created_at: datetime | None = None
    email_sent: bool = False
    consent_version: str | None = None
    consent_at: datetime | None = None


class AccountOut(BaseModel):
    user_id: int
    email: str
    name: str
    email_verified: bool = False
    created_at: datetime | None = None
    consent_version: str | None = None
    consent_at: datetime | None = None


class LegalDocumentOut(BaseModel):
    kind: str
    version: str
    title: str
    body: str


class FavoriteRouteOut(BaseModel):
    route_id: int
    short_name: str
    long_name: str
    transport_type: str
    color: str
    updated_at: datetime
    version: int | None = None


class FavoriteTripOut(BaseModel):
    origin_stop_id: int
    dest_stop_id: int
    origin_name: str
    dest_name: str
    updated_at: datetime
    version: int | None = None


class FavoriteRevision(BaseModel):
    kind: Literal["stop", "route", "trip"]
    version: int
    deleted: bool
    updated_at: datetime
    conflict: bool = False
    stop_id: int | None = None
    route_id: int | None = None
    origin_stop_id: int | None = None
    dest_stop_id: int | None = None


class FavoriteBundle(BaseModel):
    stops: list[StopOut]
    routes: list[FavoriteRouteOut] = Field(default_factory=list)
    trips: list[FavoriteTripOut] = Field(default_factory=list)
    revisions: list[FavoriteRevision] = Field(default_factory=list)
    conflicts: list[FavoriteRevision] = Field(default_factory=list)
