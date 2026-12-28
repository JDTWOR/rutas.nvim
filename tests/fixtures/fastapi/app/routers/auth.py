from fastapi import APIRouter

router = APIRouter()
lost = APIRouter()


@router.post("/token")
def token():
    pass


@lost.get("/perdida")
def perdida():
    pass
