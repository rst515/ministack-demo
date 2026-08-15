from datetime import UTC, datetime

from app.main import S3ItemWatcher, create_app
from fastapi.testclient import TestClient


class FakePaginator:
    def __init__(self, pages):
        self.pages = pages

    def paginate(self, **_kwargs):
        return self.pages


class FakeS3Client:
    def __init__(self, pages):
        self.pages = pages

    def get_paginator(self, operation):
        assert operation == "list_objects_v2"
        return FakePaginator(self.pages)


def test_poll_tracks_each_s3_key_only_once():
    client = FakeS3Client([])
    watcher = S3ItemWatcher(client, "my-tf-test-bucket")

    client.pages = [{"Contents": [{"Key": "reports/a.csv", "Size": 4, "LastModified": datetime(2026, 1, 1, tzinfo=UTC)}]}]
    assert [item.key for item in watcher.poll()] == ["reports/a.csv"]
    assert watcher.poll() == []
    assert watcher.snapshot() == [{"key": "reports/a.csv", "size": 4, "last_modified": "2026-01-01T00:00:00+00:00"}]


def test_items_endpoint_returns_discovered_items():
    app = create_app(s3_client=FakeS3Client([[]]), bucket_name="my-tf-test-bucket", poll_interval_seconds=60)
    app.state.watcher._new_items = []

    with TestClient(app) as client:
        assert client.get("/health").json() == {"status": "ok"}
        assert client.get("/items").json() == {"items": []}
