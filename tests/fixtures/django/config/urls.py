from django.urls import include, path, re_path
from rest_framework.routers import DefaultRouter

router = DefaultRouter()
router.register(r"users", UserViewSet, basename="user")

urlpatterns = [
    path("", views.home, name="home"),
    path("api/", include(router.urls)),
    path("blog/", include("blog.urls")),
    path("shop/", include(("shop.urls", "shop"), namespace="shop")),
    path("extra/", include([path("one/", views.one)])),
    re_path(r"^old/(?P<pk>\d+)/$", views.old),
]
