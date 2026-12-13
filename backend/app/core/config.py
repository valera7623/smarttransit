from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    database_url: str = (
        "postgresql+asyncpg://smarttransit:smarttransit@localhost:5432/smarttransit"
    )
    redis_url: str = "redis://localhost:6379/0"
    simulation_tick_seconds: float = 1.0
    auth_secret: str = "smarttransit-dev-secret"
    # Пустое SMTP_HOST не роняет регистрацию: ссылка пишется в лог.
    smtp_host: str = ""
    smtp_port: int = 587
    smtp_user: str = ""
    smtp_password: str = ""
    smtp_from: str = "SmartTransit <noreply@localhost>"
    smtp_tls: bool = True
    smtp_ssl: bool = False
    public_base_url: str = "http://localhost:8000"
    log_format: str = "text"
    # all — один процесс и API, и опрос фида. api — только HTTP/WebSocket.
    # worker — только опрос портала и публикация в Redis.
    app_role: str = "all"
    # Вторая копия API ставит true: каталог уже загрузил первый процесс.
    skip_catalog_import: bool = False
    # Пустой URL не шлёт алерты наружу, только пишет их в лог.
    alert_webhook_url: str = ""
    alert_min_seconds: int = 300
    # loading или partial без нового шага дольше этого срока — сигнал, не смена статуса.
    schedule_stall_seconds: int = 1800
    # Гостевое избранное. 0 отключает предел.
    favorite_cap: int = 200
    favorite_sync_per_minute: int = 30
    # Публичный сервер OSRM подходит для разработки. Свой инстанс задаётся через OSRM_BASE_URL.
    osrm_base_url: str = "https://router.project-osrm.org"
    # Пусто — GET /api/v1/tiles отвечает 404 и никуда не ходит. На сервере это http://tiles:8080.
    tile_internal_url: str = ""
    tile_raster_path: str = "/styles/basic-preview/{z}/{x}/{y}.png"
    # spb — живой GTFS-Realtime Петербурга, sim — встроенная демо-сеть Москвы.
    feed_source: str = "spb"
    feed_poll_seconds: float = 10.0
    spb_rt_base: str = "https://transport.orgp.spb.ru/Portal/transport/internalapi/gtfs/realtime"
    spb_gtfs_urls: str = (
        "https://transport.orgp.spb.ru/Portal/transport/internalapi/gtfs/feed.zip,"
        "https://github.com/deevroman/ru-gtfs/releases/download/latest/ru-spb-feed.zip"
    )
    gtfs_cache_path: str = "/tmp/smarttransit-spb-gtfs.zip"
    gtfs_max_age_hours: int = 24
    # Несколько прямоугольников lon,lat,lon,lat через «;»: один большой запрос портал режет.
    feed_bboxes: str = (
        "29.85,59.82,30.20,60.05;"
        "30.20,59.82,30.55,60.05;"
        "29.85,59.55,30.20,59.82;"
        "30.20,59.55,30.55,59.82"
    )

    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    @property
    def gtfs_url_list(self) -> list[str]:
        return [item.strip() for item in self.spb_gtfs_urls.split(",") if item.strip()]

    @property
    def feed_bbox_list(self) -> list[str]:
        return [item.strip() for item in self.feed_bboxes.split(";") if item.strip()]


settings = Settings()
