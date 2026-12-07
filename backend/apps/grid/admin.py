from django.contrib import admin
from .models import Meter, Reading, Outage
admin.site.register([Meter, Reading, Outage])
