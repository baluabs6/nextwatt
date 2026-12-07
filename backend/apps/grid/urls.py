from django.urls import include, path
from rest_framework.routers import DefaultRouter
from . import views

router = DefaultRouter()
router.register("meters", views.MeterViewSet)
router.register("readings", views.ReadingViewSet)
router.register("outages", views.OutageViewSet)

urlpatterns = [
    path("summary/", views.summary),
    path("health/", views.health),
    path("", include(router.urls)),
]
