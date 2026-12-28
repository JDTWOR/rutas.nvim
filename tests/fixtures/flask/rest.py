from flask import Flask
from flask.views import MethodView
from flask_restful import Api, Resource

app = Flask(__name__)
api = Api(app, prefix="/rest")


class TodoList(Resource):
    def get(self):
        pass

    def post(self):
        pass


class UserView(MethodView):
    def delete(self, pk):
        pass


api.add_resource(TodoList, "/todos", "/tasks")
app.add_url_rule("/users/<pk>", view_func=UserView.as_view("user"))
