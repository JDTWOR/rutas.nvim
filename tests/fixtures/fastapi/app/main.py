from fastapi import FastAPI

from app.routers import items, users as people
from .routers.auth import router as auth_router

app = FastAPI()
app.include_router(items.router, prefix="/v1")
app.include_router(people.router)
app.include_router(auth_router, prefix="/auth")


@app.get("/health")
async def health():
    return "ok"


# @app.get("/comentada")
@app.websocket("/ws")
async def ws():
    pass


@app.api_route("/multi", methods=["GET", "POST"])
def multi():
    pass


@cache.get("/no-es-ruta")
def nope():
    pass
