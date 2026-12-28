from fastapi import APIRouter

router = APIRouter(prefix="/users")


@router.delete("/{user_id}")
def remove():
    pass
