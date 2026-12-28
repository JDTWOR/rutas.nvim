# fastapi
from app import routers
from app.config import settings
from app.routers import items as things

PREFIX = "/const"


def install(app):
    app.include_router(things.extra, prefix=settings.API_V2)
    app.include_router(routers.users.admin, prefix=f"{settings.API_V2}/admin")
    app.include_router(things.dynamic, prefix=get_prefix())
    app.add_api_route(PREFIX + "/added", added, methods=["PUT"])
    app.mount("/static", StaticFiles(directory="static"))


def added():
    pass
