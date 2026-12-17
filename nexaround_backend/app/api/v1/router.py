from fastapi import APIRouter
from app.api.v1.auth import router as auth_router
from app.api.v1.attractions import router as attractions_router
from app.api.v1.categories import router as categories_router
from app.api.v1.chat import router as chat_router
from app.api.v1.itineraries import router as itineraries_router
from app.api.v1.reviews import router as reviews_router
from app.api.v1.ar import router as ar_router
from app.api.v1.budget import router as budget_router
from app.api.v1.places import router as places_router
from app.api.v1.place_reviews import (
    router as place_reviews_router, admin_router as place_reviews_admin_router,
)
from app.api.v1.explorer_points import router as explorer_points_router
from app.api.v1.place_photos import (
    router as place_photos_router, admin_router as place_photos_admin_router,
)
from app.api.v1.neva import router as neva_router
from app.api.v1.admin import router as admin_router
from app.api.v1.attractions_admin import router as attractions_admin_router
from app.api.v1.telemetry_admin import router as telemetry_admin_router
from app.api.v1.proxy import router as proxy_router
from app.api.v1.notifications import router as notifications_router
from app.api.v1.travel_stories import router as travel_stories_router
from app.api.v1.travel_stories_admin import router as travel_stories_admin_router
from app.api.v1.analytics import router as analytics_router
from app.api.v1.discovery import router as discovery_router
from app.api.v1.museums import router as museums_router
from app.api.v1.experiences import router as experiences_router
from app.api.v1.experiences_admin import router as experiences_admin_router
from app.api.v1.partner import router as partner_router
from app.api.v1.forum import router as forum_router
from app.api.v1.go import router as go_router
from app.api.v1.city_tours import router as city_tours_router
from app.api.v1.city_tours_admin import router as city_tours_admin_router
from app.api.v1.team_admin import router as team_admin_router
from app.api.v1.museums_admin import router as museums_admin_router
from app.api.v1.support_mail_admin import router as support_mail_admin_router
from app.api.v1.feedback import router as feedback_router
from app.api.v1.feedback_admin import router as feedback_admin_router
from app.api.v1.trip_wallet import router as trip_wallet_router
from app.api.v1.legal import (
    admin_router as legal_admin_router,
    partner_router as legal_partner_router,
    router as legal_router,
)

from app.api.v1.fx import admin_router as fx_admin_router, router as fx_router
from app.api.v1.billing import admin_router as billing_admin_router, router as billing_router
from app.api.v1.nearbuzz import admin_router as nearbuzz_admin_router, router as nearbuzz_router
from app.api.v1.neva_questions import (
    admin_router as neva_questions_admin_router,
    router as neva_questions_router,
)

api_router = APIRouter(prefix="/api/v1")

api_router.include_router(auth_router)
api_router.include_router(attractions_router)
api_router.include_router(categories_router)
api_router.include_router(chat_router)
api_router.include_router(itineraries_router)
api_router.include_router(reviews_router)
api_router.include_router(budget_router)
api_router.include_router(places_router)
api_router.include_router(place_reviews_router)
api_router.include_router(place_reviews_admin_router)
api_router.include_router(place_photos_router)
api_router.include_router(place_photos_admin_router)
api_router.include_router(explorer_points_router)
api_router.include_router(neva_router)
api_router.include_router(admin_router)
api_router.include_router(attractions_admin_router)
api_router.include_router(telemetry_admin_router)
api_router.include_router(proxy_router)
api_router.include_router(notifications_router)
api_router.include_router(travel_stories_router)
api_router.include_router(travel_stories_admin_router)
api_router.include_router(discovery_router)
api_router.include_router(museums_router)
api_router.include_router(experiences_router)
api_router.include_router(experiences_admin_router)
api_router.include_router(partner_router)
api_router.include_router(forum_router)
api_router.include_router(go_router)
api_router.include_router(city_tours_router)
api_router.include_router(city_tours_admin_router)
api_router.include_router(team_admin_router)
api_router.include_router(museums_admin_router)
api_router.include_router(support_mail_admin_router)
api_router.include_router(feedback_router)
api_router.include_router(feedback_admin_router)
api_router.include_router(trip_wallet_router)
api_router.include_router(legal_router)
api_router.include_router(legal_partner_router)
api_router.include_router(legal_admin_router)
api_router.include_router(fx_router)
api_router.include_router(fx_admin_router)
api_router.include_router(billing_router)
api_router.include_router(billing_admin_router)
api_router.include_router(nearbuzz_router)
api_router.include_router(nearbuzz_admin_router)
api_router.include_router(neva_questions_router)
api_router.include_router(neva_questions_admin_router)
api_router.include_router(analytics_router)
api_router.include_router(ar_router, prefix="/ar", tags=["AR"])

