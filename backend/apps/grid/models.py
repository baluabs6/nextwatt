from django.db import models


class Meter(models.Model):
    STATUS = [("online", "Online"), ("offline", "Offline")]
    meter_id = models.CharField(max_length=40, unique=True)
    location = models.CharField(max_length=120)
    status = models.CharField(max_length=10, choices=STATUS, default="online")

    class Meta:
        ordering = ["meter_id"]

    def __str__(self):
        return self.meter_id


class Reading(models.Model):
    meter = models.ForeignKey(Meter, on_delete=models.CASCADE, related_name="readings")
    ts = models.DateTimeField(db_index=True)
    kwh = models.DecimalField(max_digits=10, decimal_places=3)

    class Meta:
        unique_together = ("meter", "ts")
        ordering = ["-ts"]


class Outage(models.Model):
    SEVERITY = [("low", "Low"), ("medium", "Medium"), ("high", "High")]
    STATUS = [("open", "Open"), ("resolved", "Resolved")]
    title = models.CharField(max_length=140)
    area = models.CharField(max_length=120)
    severity = models.CharField(max_length=10, choices=SEVERITY, default="medium")
    status = models.CharField(max_length=10, choices=STATUS, default="open")
    started_at = models.DateTimeField(auto_now_add=True)
    resolved_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ["-started_at"]
