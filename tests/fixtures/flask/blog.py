from flask import Blueprint

bp = Blueprint("blog", __name__, url_prefix="/sustituido")


@bp.route("/<slug>", methods=["GET", "PUT"])
def post(slug):
    pass
