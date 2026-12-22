from typing import Optional
from pydantic import BaseModel
from uuid import UUID
from datetime import datetime


class DiscoveryHistoryBase(BaseModel):
    location: str
    mode: str
    mood: Optional[str] = None
    result: str


class DiscoveryHistoryCreate(DiscoveryHistoryBase):
    pass


class DiscoveryHistoryResponse(DiscoveryHistoryBase):
    id: UUID
    user_id: UUID
    created_at: datetime

    class Config:
        from_attributes = True


class DiscoveryGenerateRequest(BaseModel):
    location: str
    mode: str
    latitude: float
    longitude: float
    companions: str
    weather: str
    time_available: str
    mood: str
    time_of_day: str
    budget: Optional[str] = None
    # Apps that can open web links ask for them (Google Maps, official website);
    # older apps get the website as text.
    links: bool = False
    # Apps that show the plan on screen wait for it in the same request; older
    # apps get 202 and a push notification when it is ready.
    wait: bool = False

