"""Neva's ready-made questions (the client's list, 2026-12-17).

No database here: the list file, the rules for switching a question on, and
what a tapped question changes in Neva's instructions. The stored flows were
checked against a throwaway Postgres when this was built.
"""
import asyncio
import json
from collections import Counter
from pathlib import Path
from types import SimpleNamespace

import pytest
from fastapi import HTTPException
from pydantic import ValidationError

import app
from app.api.v1 import neva, neva_questions as api
from app.models.neva_question import NEEDS, NevaQuestion, NevaQuestionCategory
from app.services import neva_questions, neva_service
from tests.test_neva_places import EXCHANGES, _chat, _mode, _reply, scripted  # noqa: F401

SEED = json.loads((Path(app.__path__[0]) / "data" / "neva_questions.json").read_text(encoding="utf-8"))
QUESTIONS = [q for c in SEED["categories"] for q in c["questions"]]


# ── The list ────────────────────────────────────────────────────────────────

def test_the_client_s_list_is_whole():
    assert len(SEED["categories"]) == 28 and len(QUESTIONS) == 473
    assert all(c["name"] and c["rule"] and c["questions"] for c in SEED["categories"])
    refs = [q["ref"] for q in QUESTIONS]
    assert sorted(refs) == [n for n in range(1, 475) if n != 454], "454 repeats 351"
    assert max(Counter(q["text"].lower() for q in QUESTIONS).values()) == 1


def test_every_category_has_a_button_for_the_app():
    short = [c["short_name"] for c in SEED["categories"]]
    assert all(0 < len(n) <= 14 for n in short) and len(set(short)) == 28
    assert len({c["icon"] for c in SEED["categories"]}) == 28


def _live(*taps):
    """neva_questions.live over made-up rows: one question per category."""
    rows = [(NevaQuestionCategory(id=i, name=f"Category {i}", short_name=f"C{i}" if i > 1 else "", icon="x"),
             i * 10, f"Question {i}", t) for i, t in enumerate(taps, start=1)]

    class _Rows:
        async def execute(self, _):
            return SimpleNamespace(all=lambda: rows)
    return asyncio.run(neva_questions.live(_Rows()))


def test_popular_is_what_was_tapped_most():
    out = _live(4, 0, 9, 1, 2)
    assert [q["id"] for q in out["popular"]] == [30, 10, 50]
    assert out["popular"][0] == {"id": 30, "text": "Question 3", "category_id": 3}
    assert [c["short_name"] for c in out["categories"]] == ["Category 1", "C2", "C3", "C4", "C5"]


def test_nothing_is_called_popular_before_people_tap():
    assert _live(0, 5, 2)["popular"] == [] and _live()["categories"] == []


def test_nothing_starts_as_checked_and_what_we_cannot_do_starts_hidden():
    assert {q["status"] for q in QUESTIONS} == {"draft", "hidden"}
    assert {q["needs"] for q in QUESTIONS} == set(NEEDS)
    assert all(q["status"] == "hidden" and q["note"] for q in QUESTIONS if q["needs"] == "no_service")
    assert all(q["must_search"] for q in QUESTIONS if q["needs"] == "places")


def test_no_question_assumes_indian_rupees():
    assert not [q["text"] for q in QUESTIONS if "₹" in q["text"]]


# ── Switching on ────────────────────────────────────────────────────────────

class _DB:
    """Just enough of a session for the edit endpoint."""

    def __init__(self, *rows):
        self.rows = {(type(r), r.id): r for r in rows}
        self.saved = False

    async def get(self, model, row_id):
        return self.rows.get((model, row_id))

    async def execute(self, *_):
        return SimpleNamespace(first=lambda: None)

    async def commit(self):
        self.saved = True

    async def refresh(self, _):
        return None


def _question(**kw):
    return NevaQuestion(**{**dict(
        id=5, ref=247, category_id=1, text="Find a nearby ATM.", needs="places", must_search=True,
        status="draft", is_live=False, note="", taps=0, sort_order=1), **kw})


def _edit(q, **changes):
    request = SimpleNamespace(state=SimpleNamespace())
    db = _DB(q)
    out = asyncio.run(api.update_question(q.id, api.QuestionUpdate(**changes), request, db=db, admin="asha"))
    return out, db, request.state.audit_detail


def test_a_question_goes_live_only_once_it_is_correct():
    with pytest.raises(HTTPException) as e:
        _edit(_question(), is_live=True)
    assert e.value.status_code == 422
    out, db, detail = _edit(_question(), status="correct", is_live=True)
    assert out["is_live"] and out["status"] == "correct" and db.saved
    assert out["checked_by"] == "asha" and out["checked_at"]
    assert detail["status"] == "correct" and detail["is_live"] is True


@pytest.mark.parametrize("status", ["draft", "needs_fix", "hidden"])
def test_taking_correct_away_switches_it_off(status):
    out, *_ = _edit(_question(status="correct", is_live=True), status=status)
    assert out["is_live"] is False and out["status"] == status


def test_switching_off_keeps_it_correct():
    out, *_ = _edit(_question(status="correct", is_live=True, checked_by="ravi"), is_live=False)
    assert out["status"] == "correct" and not out["is_live"] and out["checked_by"] == "ravi"


def test_a_question_needs_words():
    with pytest.raises(ValidationError):
        api.QuestionCreate(category_id=1, text="   ")
    assert api.QuestionCreate(category_id=1, text="  Find \n an ATM. ").text == "Find an ATM."


# ── What a tap changes ──────────────────────────────────────────────────────

GUIDE = neva_questions.Guide("Shopping", "Use live stock data; verify price.", True)


def test_a_tapped_question_must_search_and_carries_its_category_s_rule(scripted):  # noqa: F811
    calls, script, results = scripted
    results[3000] = EXCHANGES
    script.extend([_reply(call="currency exchange"), _reply(text="LuLu Exchange is closest.\n[pins:1]")])
    _chat("Find a currency exchange counter.", guide=GUIDE)
    assert [_mode(c) for c in calls["gemini"]] == ["ANY", "NONE"]
    system = calls["gemini"][0]["body"]["system_instruction"]["parts"][0]["text"]
    assert "Use live stock data; verify price." in system
    assert "Whatever of this you cannot check, ask the user to confirm" in system


def test_an_advice_question_may_answer_without_searching(scripted):  # noqa: F811
    calls, script, _ = scripted
    script.append(_reply(text="Call your insurer's emergency line first."))
    reply = _chat("I need help contacting my travel insurance provider.", guide=GUIDE._replace(must_search=False))
    assert _mode(calls["gemini"][0]) == "AUTO" and reply["places"] == []


def test_typed_chat_gets_no_question_rules(scripted):  # noqa: F811
    calls, script, _ = scripted
    script.append(_reply(text="Hi!"))
    _chat("hello")
    assert "THIS QUESTION:" not in calls["gemini"][0]["body"]["system_instruction"]["parts"][0]["text"]


@pytest.fixture
def chat_endpoint(monkeypatch):
    """POST /neva/chat with the database and Neva replaced."""
    seen = {"guides": [], "taps": [], "looked_up": []}

    async def _nothing(*a, **k):
        return None

    async def _key(db):
        return "k"

    async def _live_guide(db, question_id):
        seen["looked_up"].append(question_id)
        return GUIDE if question_id == 5 else None

    async def _tap(question_id):
        seen["taps"].append(question_id)

    async def _neva(message, *, guide=None, **k):
        seen["guides"].append(guide)
        return {"text": "Hi!", "places": [], "query": "", "radius_m": 0, "lang": "en"}

    monkeypatch.setattr(neva.plan_service, "check_neva", _nothing)
    monkeypatch.setattr(neva.plan_service, "count_neva", _nothing)
    monkeypatch.setattr(neva, "_gemini_key", _key)
    monkeypatch.setattr(neva.neva_questions, "live_guide", _live_guide)
    monkeypatch.setattr(neva.neva_questions, "count_tap", _tap)
    monkeypatch.setattr(neva.neva_service, "chat", _neva)
    monkeypatch.setattr(neva.neva_voice, "speech_for", lambda *a, **k: [])

    def ask(**body):
        return asyncio.run(neva.neva_chat(
            neva.NevaChatRequest(message="Find an ATM.", **body), db=None, current_user=SimpleNamespace(id="u")))
    return ask, seen


def test_the_chat_endpoint_uses_and_counts_a_live_question(chat_endpoint):
    ask, seen = chat_endpoint
    assert ask(question_id=5).text == "Hi!"
    assert seen["guides"] == [GUIDE] and seen["taps"] == [5]


def test_a_question_switched_off_is_answered_like_typed_words(chat_endpoint):
    ask, seen = chat_endpoint
    assert ask(question_id=6).text == "Hi!"
    assert seen["guides"] == [None] and seen["taps"] == []


def test_apps_that_know_nothing_of_questions_are_unaffected(chat_endpoint):
    ask, seen = chat_endpoint
    ask()
    assert seen["guides"] == [None] and seen["looked_up"] == [] and seen["taps"] == []


def test_guide_for_reads_the_question_and_its_category():
    c = NevaQuestionCategory(id=1, name="Shopping", rule="Be careful.", is_active=True)
    assert neva_questions.guide_for(_question(), c) == ("Shopping", "Be careful.", True, "", (), ())
    worded = neva_questions.guide_for(_question(keep_words="kind:beach, Beach ", drop_words="club,, bar"), c)
    assert worded.keep == ("kind:beach", "beach") and worded.drop == ("club", "bar")
    tipped = neva_questions.guide_for(_question(tip="Search 'yoga studio'."), c)
    assert tipped.tip == "Search 'yoga studio'."


def test_a_category_without_a_rule_adds_none():
    text = neva_service._guide_rules(neva_questions.Guide("Mine", " ", True))
    assert '"Mine" list' in text and "What matters" not in text


# ── Tips, after wrong test answers (2026-12-18) ─────────────────────────────

def test_a_question_s_tip_reaches_neva(scripted):  # noqa: F811
    calls, script, results = scripted
    results[3000] = EXCHANGES
    script.extend([_reply(call="currency exchange"), _reply(text="LuLu Exchange is closest.\n[pins:1]")])
    _chat("Find a currency exchange counter.", guide=GUIDE._replace(tip="Search 'currency exchange', never banks."))
    system = calls["gemini"][0]["body"]["system_instruction"]["parts"][0]["text"]
    assert "- How to answer it: Search 'currency exchange', never banks." in system


def test_no_tip_adds_nothing():
    assert "How to answer it" not in neva_service._guide_rules(GUIDE)
    assert "How to answer it" not in neva_service._guide_rules(GUIDE._replace(tip="  "))


def test_a_shop_that_sells_is_no_rental_for_any_question():
    """Camera, suitcase and laptop shops were offered as rentals (2026-12-17)."""
    assert "a shop that sells something does not rent or repair it" in neva_service.NEVA_HONESTY_RULES


def test_the_panel_saves_a_tip():
    out, db, detail = _edit(_question(tip=""), tip="Search 'post office'.")
    assert out["tip"] == "Search 'post office'." and db.saved and detail["fields"] == ["tip"]
    assert api.QuestionCreate(category_id=1, text="Find a scale.").tip == ""
    with pytest.raises(ValidationError):
        api.QuestionUpdate(tip="x" * 1001)


def test_the_panel_saves_place_words():
    out, db, detail = _edit(_question(keep_words="", drop_words=""), keep_words="kind:beach", drop_words="club, bar")
    assert (out["keep_words"], out["drop_words"]) == ("kind:beach", "club, bar") and db.saved
    assert sorted(detail["fields"]) == ["drop_words", "keep_words"]
    assert api.QuestionCreate(category_id=1, text="Find a beach.").keep_words == ""
    with pytest.raises(ValidationError):
        api.QuestionUpdate(drop_words="x" * 501)


def test_place_words_are_read_loosely():
    assert neva_questions.words(" Pottery , kind:art  studio,,") == ("pottery", "kind:art studio")
    assert neva_questions.words(None) == ()
