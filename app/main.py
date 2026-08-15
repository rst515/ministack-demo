"""HTTP service that exposes objects newly discovered in an S3 bucket."""

from __future__ import annotations

import os
import threading
from contextlib import asynccontextmanager
from dataclasses import asdict, dataclass
from datetime import UTC, datetime
from typing import Any

import boto3
import structlog
from botocore.client import BaseClient
from fastapi import FastAPI

logger = structlog.get_logger(__name__)


@dataclass(frozen=True, slots=True)
class S3Item:
    key: str
    size: int
    last_modified: str


class S3ItemWatcher:
    """Keeps an in-memory list of objects discovered in the watched bucket."""

    def __init__(self, s3_client: BaseClient, bucket_name: str) -> None:
        self._s3 = s3_client
        self._bucket_name = bucket_name
        self._known_keys: set[str] = set()
        self._new_items: list[S3Item] = []
        self._lock = threading.Lock()

    def poll(self) -> list[S3Item]:
        """List the bucket and return items newly found in this polling cycle."""
        current_items = self._list_items()
        with self._lock:
            discovered = [item for item in current_items if item.key not in self._known_keys]
            self._known_keys.update(item.key for item in current_items)
            self._new_items.extend(discovered)

        if discovered:
            logger.info("s3_items_discovered", bucket=self._bucket_name, count=len(discovered))
        else:
            logger.debug("s3_poll_complete", bucket=self._bucket_name, count=0)
        return discovered

    def snapshot(self) -> list[dict[str, Any]]:
        with self._lock:
            return [asdict(item) for item in self._new_items]

    def _list_items(self) -> list[S3Item]:
        paginator = self._s3.get_paginator("list_objects_v2")
        items: list[S3Item] = []
        for page in paginator.paginate(Bucket=self._bucket_name):
            for item in page.get("Contents", []):
                modified = item["LastModified"]
                if isinstance(modified, datetime):
                    modified = modified.astimezone(UTC).isoformat()
                items.append(S3Item(key=item["Key"], size=item["Size"], last_modified=str(modified)))
        return items


class PollingWorker:
    def __init__(self, watcher: S3ItemWatcher, interval_seconds: float) -> None:
        self._watcher = watcher
        self._interval_seconds = interval_seconds
        self._stop_event = threading.Event()
        self._thread = threading.Thread(target=self._run, name="s3-poller", daemon=True)

    def start(self) -> None:
        self._thread.start()

    def stop(self) -> None:
        self._stop_event.set()
        self._thread.join(timeout=self._interval_seconds + 1)

    def _run(self) -> None:
        while not self._stop_event.is_set():
            try:
                self._watcher.poll()
            except Exception:
                logger.exception("s3_poll_failed")
            self._stop_event.wait(self._interval_seconds)


def create_app(
    s3_client: BaseClient | None = None,
    bucket_name: str | None = None,
    poll_interval_seconds: float | None = None,
) -> FastAPI:
    """Create the API application; parameters allow dependency injection in tests."""
    structlog.configure(processors=[structlog.processors.JSONRenderer()])
    bucket = bucket_name or os.environ.get("S3_BUCKET_NAME", "my-tf-test-bucket")
    interval = poll_interval_seconds or float(os.environ.get("POLL_INTERVAL_SECONDS", "10"))
    client = s3_client or boto3.client("s3", region_name=os.environ.get("AWS_REGION", "eu-west-2"))
    watcher = S3ItemWatcher(client, bucket)
    worker = PollingWorker(watcher, interval)

    @asynccontextmanager
    async def lifespan(_: FastAPI):
        logger.info("s3_watcher_starting", bucket=bucket, interval_seconds=interval)
        worker.start()
        yield
        worker.stop()
        logger.info("s3_watcher_stopped", bucket=bucket)

    app = FastAPI(title="S3 Item Watcher", lifespan=lifespan)

    @app.get("/health")
    def health() -> dict[str, str]:
        return {"status": "ok"}

    @app.get("/items")
    def items() -> dict[str, list[dict[str, Any]]]:
        return {"items": watcher.snapshot()}

    app.state.watcher = watcher
    return app


app = create_app()
