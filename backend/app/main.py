import asyncio
import json
import logging
from contextlib import asynccontextmanager, suppress

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from redis.asyncio import Redis

from app.api.router import router as api_router
from app.api.stream import router as stream_router
from app.core.config import settings
from app.core.db import engine, wait_for_db
from app.services.accounts import ensure_account_tables
from app.services.catalog import load_graph
from app.services.cities import primary_city, snapshot_key, updates_channel
from app.services.live import load_snapshot, runs_ingest, startup_duties
from app.services.demo_city import DEMO_GRAPH
from app.services.gtfs_import import (
    download_gtfs,
    ensure_gtfs_columns,
    parse_gtfs_zip,
    replace_catalog,
    shapes_count,
    stops_count,
    store_shapes,
)
from app.services.planner import build_network
from app.services.alerts import ScheduleAlerter
from app.services.schedule_import import (
    ensure_schedule_tables,
    import_schedule,
    read_schedule_status,
    remember_schedule_error,
    schedule_is_ready,
)
from app.services.simulator import Simulator
from app.services.spb_feed import SpbClient, SpbFeed

log = logging.getLogger(__name__)


class _JsonFormatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        payload = {
            "time": self.formatTime(record, "%Y-%m-%dT%H:%M:%S%z"),
            "level": record.levelname,
            "logger": record.name,
            "message": record.getMessage(),
        }
        if record.exc_info:
            payload["exception"] = self.formatException(record.exc_info)
        return json.dumps(payload, ensure_ascii=False)


def configure_logging() -> None:
    handler = logging.StreamHandler()
    if settings.log_format == "json":
        handler.setFormatter(_JsonFormatter())
    else:
        handler.setFormatter(logging.Formatter("%(asctime)s %(levelname)s %(name)s: %(message)s"))
    root = logging.getLogger()
    root.handlers.clear()
    root.addHandler(handler)
    root.setLevel(logging.INFO)


@asynccontextmanager
async def lifespan(app: FastAPI):
    configure_logging()
    await wait_for_db()
    await ensure_gtfs_columns()
    await ensure_account_tables()
    if settings.feed_source == "spb" and not settings.skip_catalog_import:
        await _import_spb_catalog()
    elif settings.skip_catalog_import:
        log.info("catalog import skipped; this replica only reads Postgres")
    graph = await _load_graph()
    app.state.network = build_network(graph)
    app.state.graph = graph
    app.state.graphs = {primary_city(): graph}
    app.state.networks = {primary_city(): app.state.network}
    redis = Redis.from_url(settings.redis_url, decode_responses=True)
    await _wait_redis(redis)
    app.state.redis = redis
    app.state.spb_feed = None
    worker_stop = None
    task = None
    schedule_task = None
    schedule_watch = None
    demo_task = None
    demo_stop = None
    client = None
    if settings.feed_source == "spb":
        app.state.graphs["moscow"] = DEMO_GRAPH
        app.state.networks["moscow"] = build_network(DEMO_GRAPH)
    duties = startup_duties(settings.app_role)
    ingest = duties["ingest"]
    log.info("role=%s ingest=%s schedule=%s", settings.app_role, ingest, duties["schedule"])
    if not ingest:
        log.info("api replica reads Redis only; feed poll and schedule import stay on the worker")
    elif settings.feed_source == "spb":
        client = SpbClient(settings.spb_rt_base, settings.feed_bbox_list)
        feed = SpbFeed(graph, redis, client, settings.feed_poll_seconds)
        app.state.spb_feed = feed
        task = asyncio.create_task(feed.run(), name="spb-feed")
        schedule_task = asyncio.create_task(_load_schedule(), name="schedule")
        schedule_watch = asyncio.create_task(_watch_schedule(), name="schedule-watch")
        demo = Simulator(
            DEMO_GRAPH,
            redis,
            settings.simulation_tick_seconds,
            snapshot_key=snapshot_key("moscow"),
            channel=updates_channel("moscow"),
        )
        demo_task = asyncio.create_task(demo.run(), name="moscow-demo")
        demo_stop = demo.stop
        worker_stop = feed.stop
        log.info("ready: live feed spb, routes=%s stops=%s", len(graph.routes), len(graph.stops))
    else:
        simulator = Simulator(graph, redis, settings.simulation_tick_seconds)
        task = asyncio.create_task(simulator.run(), name="simulator")
        worker_stop = simulator.stop
        log.info("ready: simulator, routes=%s stops=%s", len(graph.routes), len(graph.stops))
    try:
        yield
    finally:
        if worker_stop is not None:
            worker_stop()
        if task is not None:
            task.cancel()
            with suppress(asyncio.CancelledError):
                await task
        if schedule_task is not None:
            schedule_task.cancel()
            with suppress(asyncio.CancelledError):
                await schedule_task
        if schedule_watch is not None:
            schedule_watch.cancel()
            with suppress(asyncio.CancelledError):
                await schedule_watch
        if demo_stop is not None:
            demo_stop()
        if demo_task is not None:
            demo_task.cancel()
            with suppress(asyncio.CancelledError):
                await demo_task
        if client is not None:
            await client.aclose()
        await redis.aclose()
        await engine.dispose()


app = FastAPI(
    title="SmartTransit",
    version="0.1.0",
    summary="Мониторинг общественного транспорта в реальном времени",
    lifespan=lifespan,
)
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)
app.include_router(api_router)
app.include_router(stream_router)


@app.get("/health", tags=["system"])
async def health(request: Request) -> dict:
    """Процесс жив, даже если фид молчит: иначе Docker перезапустит API зря.

    Качество фида лежит в поле feed. Его же смотрит внешний монитор.
    """
    redis = getattr(request.app.state, "redis", None)
    redis_ok = False
    feed = None
    if redis is not None:
        try:
            await redis.ping()
            redis_ok = True
            snapshot = await load_snapshot(redis, apply_lag=False)
            if snapshot.feed is not None:
                feed = snapshot.feed.model_dump(mode="json")
        except Exception:
            log.exception("health redis check failed")
    return {
        "status": "ok" if redis_ok else "degraded",
        "role": settings.app_role,
        "ingest": runs_ingest(settings.app_role),
        "redis": redis_ok,
        "feed": feed,
    }


@app.get("/", include_in_schema=False)
async def root() -> dict[str, str]:
    return {"service": "smarttransit", "docs": "/docs", "health": "/health"}


async def _load_schedule() -> None:
    """Расписание догружается в фоне и не задерживает живой фид."""
    try:
        await ensure_schedule_tables()
        if await schedule_is_ready():
            log.info("schedule already loaded")
            return
        payload = await download_gtfs(
            settings.gtfs_url_list,
            settings.gtfs_cache_path,
            settings.gtfs_max_age_hours,
        )
        await import_schedule(payload)
    except Exception as exc:
        await remember_schedule_error(exc)
        log.exception("schedule import failed; realtime feed stays available")


async def _watch_schedule() -> None:
    """Отдельная задача: зависший INSERT не должен мешать заметить паузу."""
    alerter = ScheduleAlerter()
    while True:
        await asyncio.sleep(60)
        try:
            await alerter.observe(await read_schedule_status())
        except Exception:
            log.exception("schedule stall check failed")


async def _import_spb_catalog() -> None:
    try:
        loaded = await stops_count()
        shaped = await shapes_count()
        if loaded >= 100 and shaped > 0:
            log.info("catalog already loaded: stops=%s shapes=%s", loaded, shaped)
            return
        payload = await download_gtfs(
            settings.gtfs_url_list,
            settings.gtfs_cache_path,
            settings.gtfs_max_age_hours,
        )
        catalog = parse_gtfs_zip(payload)
        if loaded < 100:
            await replace_catalog(catalog)
        await store_shapes(catalog)
    except Exception:
        log.exception("spb gtfs import failed; database catalog stays as it is")


async def _load_graph():
    last: Exception | None = None
    for attempt in range(1, 31):
        try:
            return await load_graph()
        except Exception as exc:
            last = exc
            log.info("graph not ready (%s/30): %s", attempt, exc)
            await asyncio.sleep(1)
    raise RuntimeError("Не удалось загрузить маршруты") from last


async def _wait_redis(redis: Redis) -> None:
    last: Exception | None = None
    for attempt in range(1, 31):
        try:
            await redis.ping()
            return
        except Exception as exc:
            last = exc
            log.info("redis not ready (%s/30): %s", attempt, exc)
            await asyncio.sleep(1)
    raise RuntimeError("Redis недоступен") from last
