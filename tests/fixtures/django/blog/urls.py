from django.urls import path

urlpatterns = [
    path("<slug:slug>/", PostView.as_view(template_name="x.html"), name="post"),
]
