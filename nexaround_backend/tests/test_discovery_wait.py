"""Discovery plan shown on screen (wait=true) vs. pushed later (older apps)."""
import asyncio
import uuid
from types import SimpleNamespace

import pytest
from fastapi import BackgroundTasks, HTTPException, Response

from app.api.v1 import discovery as D
from app.schemas.discovery_history import DiscoveryGenerateRequest


def req(**kw):
    base = dict(location="Aluva", mode="Explore", latitude=10.1, longitude=76.35, companions="Solo",
                weather="☀️ Sunny", time_available="5 Hours", mood="Bored", time_of_day="2:30 PM", links=True)
    base.update(kw)
    return DiscoveryGenerateRequest(**base)


class FakeRequest:
    def __init__(self, gone=False):
        self.gone = gone

    async def is_disconnected(self):
        return self.gone


class FakeRepo:
    saved = []

    def __init__(self, db):
        pass

    async def create(self, item):
        item.id = uuid.uuid4()
        FakeRepo.saved.append(item)
        return item


class FakeSession:
    async def __aenter__(self):
        return self

    async def __aexit__(self, *a):
        return False

    async def execute(self, q):
        user = SimpleNamespace(preferences={"fcm_tokens": ["tok"]})
        return SimpleNamespace(scalar_one_or_none=lambda: user)


@pytest.fixture
def world(monkeypatch):
    pushes, delay = [], {"s": 0}

    async def no_limit(uid):
        return None

    async def setting(self, key):
        return "key"

    async def write_plan(**kw):
        await asyncio.sleep(delay["s"])
        return "# 🌟 Today's Discovery\n\nplan text"

    async def send(**kw):
        pushes.append(kw)

    import app.services.fcm_service as fcm
    monkeypatch.setattr(D.plan_service, "check_discover", no_limit)
    monkeypatch.setattr(D.SettingsService, "get_setting", setting)
    monkeypatch.setattr(D.discovery_writer, "write_plan", write_plan)
    monkeypatch.setattr(D, "async_session", FakeSession)
    monkeypatch.setattr(D, "DiscoveryHistoryRepository", FakeRepo)
    monkeypatch.setattr(fcm, "send_to_tokens", send)
    FakeRepo.saved = []
    return SimpleNamespace(pushes=pushes, delay=delay)


def call(data, request, tasks=None, response=None):
    user = SimpleNamespace(id=uuid.uuid4())
    return D.generate_discovery(data=data, background_tasks=tasks or BackgroundTasks(), request=request,
                                response=response or Response(), db=None, current_user=user)


def test_old_app_gets_202_and_a_push_later(world):
    tasks, response = BackgroundTasks(), Response()
    out = asyncio.run(call(req(), FakeRequest(), tasks, response))
    assert out == {"status": "generating"} and len(tasks.tasks) == 1
    asyncio.run(tasks())
    assert len(world.pushes) == 1 and len(FakeRepo.saved) == 1


def test_waiting_app_gets_the_plan_and_no_push(world):
    response = Response()
    out = asyncio.run(call(req(wait=True), FakeRequest(), response=response))
    assert response.status_code == 200
    assert out["status"] == "ready" and out["result"].startswith("# 🌟") and out["id"] == str(FakeRepo.saved[0].id)
    assert out["mode"] == "Explore" and out["mood"] == "Bored"
    assert world.pushes == []            # the user is looking at it
    assert len(FakeRepo.saved) == 1      # still kept in history


def test_app_gone_before_ready_gets_a_push(world):
    out = asyncio.run(call(req(wait=True), FakeRequest(gone=True)))
    assert out["status"] == "ready"
    assert len(world.pushes) == 1


def test_cancelled_wait_still_finishes_and_pushes(world):
    world.delay["s"] = 0.05

    async def go():
        t = asyncio.create_task(call(req(wait=True), FakeRequest()))
        await asyncio.sleep(0.01)
        t.cancel()
        with pytest.raises(asyncio.CancelledError):
            await t
        await asyncio.sleep(0.1)          # the plan goes on without the app

    asyncio.run(go())
    assert len(FakeRepo.saved) == 1 and len(world.pushes) == 1


def test_failed_plan_is_an_error_not_an_empty_plan(world, monkeypatch):
    async def broken(**kw):
        raise RuntimeError("gemini down")

    monkeypatch.setattr(D.discovery_writer, "write_plan", broken)
    with pytest.raises(HTTPException) as e:
        asyncio.run(call(req(wait=True), FakeRequest()))
    assert e.value.status_code == 502 and world.pushes == []
