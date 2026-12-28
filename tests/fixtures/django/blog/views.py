from rest_framework import generics, viewsets
from rest_framework.decorators import action, api_view


class BaseList(generics.ListCreateAPIView):
    pass


class PostView(BaseList):
    http_method_names = ["get", "head"]


class UserViewSet(viewsets.ModelViewSet):
    lookup_field = "slug"

    @action(detail=True, methods=["post"], url_path="set-password")
    def set_password(self, request, slug=None):
        pass

    @action(detail=False)
    def recent(self, request):
        pass


@api_view(["GET", "POST"])
def one(request):
    pass
