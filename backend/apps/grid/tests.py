from django.contrib.auth import get_user_model
from django.core.cache import cache
from rest_framework.test import APITestCase
from .models import Meter, Outage


class ApiTests(APITestCase):
    def setUp(self):
        cache.clear()
        self.user = get_user_model().objects.create_user("op", password="pw")

    def test_health_ok(self):
        res = self.client.get("/api/health/")
        self.assertEqual(res.status_code, 200)
        self.assertTrue(res.data["db"])

    def test_summary_counts(self):
        Meter.objects.create(meter_id="M1", location="A", status="offline")
        res = self.client.get("/api/summary/")
        self.assertEqual(res.data["meters_total"], 1)
        self.assertEqual(res.data["meters_offline"], 1)

    def test_anonymous_cannot_create_outage(self):
        res = self.client.post("/api/outages/", {"title": "x", "area": "y"})
        self.assertIn(res.status_code, (401, 403))

    def test_create_and_resolve_outage(self):
        self.client.force_authenticate(self.user)
        res = self.client.post("/api/outages/", {"title": "Feeder trip", "area": "North", "severity": "high"})
        self.assertEqual(res.status_code, 201)
        self.assertEqual(self.client.get("/api/summary/").data["open_outages"], 1)
        res = self.client.post(f"/api/outages/{res.data['id']}/resolve/")
        self.assertEqual(res.data["status"], "resolved")
        self.assertEqual(self.client.get("/api/summary/").data["open_outages"], 0)
        self.assertEqual(Outage.objects.filter(status="open").count(), 0)
