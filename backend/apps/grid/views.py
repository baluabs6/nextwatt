import logging
from django.core.cache import cache
from django.db import connection
from django.db.models import Sum
from django.middleware.csrf import get_token
from django.utils import timezone
from rest_framework import decorators, response, viewsets
from rest_framework.decorators import api_view, permission_classes
from rest_framework.permissions import AllowAny
from .models import Meter, Outage, Reading
from .serializers import MeterSerializer, OutageSerializer, ReadingSerializer

log = logging.getLogger("nextwatt.grid")
SUMMARY_KEY = "dashboard:summary"


class MeterViewSet(viewsets.ModelViewSet):
    queryset = Meter.objects.all()
    serializer_class = MeterSerializer

    def perform_update(self, serializer):
        serializer.save()
        cache.delete(SUMMARY_KEY)


class ReadingViewSet(viewsets.ModelViewSet):
    queryset = Reading.objects.select_related("meter")
    serializer_class = ReadingSerializer

    def perform_create(self, serializer):
        serializer.save()
        cache.delete(SUMMARY_KEY)


class OutageViewSet(viewsets.ModelViewSet):
    queryset = Outage.objects.all()
    serializer_class = OutageSerializer

    def perform_create(self, serializer):
        obj = serializer.save()
        cache.delete(SUMMARY_KEY)
        log.warning("outage_created id=%s area=%s severity=%s", obj.id, obj.area, obj.severity)

    @decorators.action(detail=True, methods=["post"])
    def resolve(self, request, pk=None):
        obj = self.get_object()
        obj.status = "resolved"
        obj.resolved_at = timezone.now()
        obj.save(update_fields=["status", "resolved_at"])
        cache.delete(SUMMARY_KEY)
        log.info("outage_resolved id=%s", obj.id)
        return response.Response(OutageSerializer(obj).data)


@api_view(["GET"])
@permission_classes([AllowAny])
def summary(request):
    get_token(request._request)
    data = cache.get(SUMMARY_KEY)
    if data is None:
        data = {
            "meters_total": Meter.objects.count(),
            "meters_offline": Meter.objects.filter(status="offline").count(),
            "open_outages": Outage.objects.filter(status="open").count(),
            "total_kwh": float(Reading.objects.aggregate(s=Sum("kwh"))["s"] or 0),
            "generated_at": timezone.now().isoformat(),
        }
        cache.set(SUMMARY_KEY, data, timeout=15)
    return response.Response(data)


@api_view(["GET"])
@permission_classes([AllowAny])
def health(request):
    status = {"db": False, "redis": False}
    try:
        with connection.cursor() as cursor:
            cursor.execute("SELECT 1")
        status["db"] = True
    except Exception as exc:
        log.error("health_check_failed db=%s", exc)
    cache.set("health", "ok", 5)
    status["redis"] = cache.get("health") == "ok"
    if not status["redis"]:
        log.warning("health_degraded redis_unavailable")
    return response.Response(status, status=200 if status["db"] else 503)
