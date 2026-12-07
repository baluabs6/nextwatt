from rest_framework import serializers
from .models import Meter, Reading, Outage


class MeterSerializer(serializers.ModelSerializer):
    class Meta:
        model = Meter
        fields = "__all__"


class ReadingSerializer(serializers.ModelSerializer):
    class Meta:
        model = Reading
        fields = "__all__"


class OutageSerializer(serializers.ModelSerializer):
    class Meta:
        model = Outage
        fields = "__all__"
        read_only_fields = ["status", "started_at", "resolved_at"]
