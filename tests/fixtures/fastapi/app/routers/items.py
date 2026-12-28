from fastapi import APIRouter

router = APIRouter(prefix="/items", tags=["items"])


@router.get("/{item_id}")
def show(item_id: int):
    pass


@router.post("")
def create():
    pass
