from flask import Flask

from blog import bp


def create_app():
    app = Flask(__name__)
    app.register_blueprint(bp, url_prefix="/blog")

    @app.route("/")
    def index():
        return "hola"

    return app
