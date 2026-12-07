# ⚡ Next Watt – Grid Operations Platform

A full-stack web application for **Next Watt**, a power/utility organization, to monitor smart meters, track electricity usage and manage outages in near real time.

| Layer | Technology |
|---|---|
| Frontend | AngularJS 1.8 (served by Nginx) |
| Backend | Django 5 + Django REST Framework, Gunicorn |
| Database | PostgreSQL 16 |
| Cache / sessions | Redis 7 |
| Primary cloud | **Microsoft Azure** |
| Disaster recovery | **AWS** (warm standby) |
| Secrets | **Terraform** generates them and stores them in Azure Key Vault / AWS Secrets Manager |
| Monitoring | **Splunk** (HTTP Event Collector) |

---

## 1. About the application

**Purpose:** give control-room operators and field teams one place to see grid health and react to outages quickly, and give the business a reliable base to add billing and customer features later.

**Features**

- **Live dashboard**: total meters, offline meters, open outages and total kWh. Auto-refreshes every 10 seconds.
- **Outage management**: report an outage (title, area, severity) and resolve it. Every change is logged to Splunk.
- **Meter and reading APIs**: REST endpoints for meters and consumption readings. Readings are de-duplicated on `(meter, timestamp)` so late or replayed device data does not corrupt totals.
- **Redis caching**: dashboard summary is cached for 15 seconds, so a storm-day traffic spike hits Redis, not PostgreSQL. Sessions also live in Redis.
- **Health endpoint** `/api/health/`: returns 200 when PostgreSQL is reachable and reports Redis status in the body. If Redis is down the app stays up (slower, straight from PostgreSQL) instead of triggering a failover.
- **Django admin** at `/admin/` for back-office data management.
- **Login and access**: reads are public (outage map style), writes require login via `/api-auth/login/` (link in the dashboard header). CSRF protection is wired between Django and AngularJS.

**Main API endpoints**

| Method | Path | Description |
|---|---|---|
| GET | `/api/summary/` | Cached dashboard numbers |
| GET | `/api/health/` | Liveness check (200 if DB up, 503 if not) plus Redis status |
| GET/POST | `/api/outages/` | List / create outages |
| POST | `/api/outages/{id}/resolve/` | Resolve an outage |
| GET/POST | `/api/meters/`, `/api/readings/` | Meters and readings |

**Real-time issues this design addresses**

| Problem | Mitigation here |
|---|---|
| Traffic spikes during storms | Redis cache + stateless Gunicorn workers behind App Service scale-out |
| Redis outage | Cache errors are ignored; requests fall back to PostgreSQL |
| Late / duplicate meter data | Unique constraint on `(meter, ts)`, all times stored in UTC |
| Cloud outage | AWS warm standby + DNS failover |
| Leaked credentials | No secrets in code; Terraform + vaults + managed identity |
| Blind spots | Structured logs and alerts in Splunk |
| Monitoring tool down | Splunk handler is async and swallows errors so the app never fails because of logging |

> Scaling note: for very high meter ingestion (thousands of readings/sec), add Kafka/MQTT and TimescaleDB in front of `Reading`. The current design is the operations/dashboard tier.

---

## 2. System architecture

### 2.1 High-level view

```
                               ┌──────────────────────────┐
   Operators / Customers  ───► │  DNS: Route 53 failover  │  (app.nextwatt.com, TTL 60s)
        (Browser)              │  health check /api/health│
                               └────────────┬─────────────┘
                          PRIMARY (healthy) │            SECONDARY (only if primary fails)
              ┌─────────────────────────────┘                          │
              ▼                                                        ▼
┌──────────────────────────────── AZURE (PRIMARY) ─────────────┐   ┌──────────────── AWS (DISASTER RECOVERY) ───────────────┐
│                                                               │   │                                                        │
│  ┌───────────────────────┐   ┌─────────────────────────────┐  │   │  ┌──────────────┐    ┌──────────────────────────┐      │
│  │ App Service: Frontend │   │ App Service: Backend        │  │   │  │ ALB          │──► │ ECS (Fargate) Django     │      │
│  │ Nginx + AngularJS     │──►│ Django + DRF (Gunicorn)     │  │   │  │              │    │ desired_count 0 → 3      │      │
│  └───────────────────────┘   │ System-assigned Managed ID  │  │   │  └──────────────┘    └───────┬──────────┬───────┘      │
│            ▲                 └───────┬───────────┬─────────┘  │   │                              │          │              │
│            │ pull images             │           │            │   │                     ┌────────▼───┐  ┌───▼──────────┐   │
│  ┌─────────┴────────┐        ┌───────▼─────┐ ┌───▼─────────┐  │   │                     │ RDS Postgres│  │ElastiCache   │   │
│  │ Azure Container  │        │ PostgreSQL  │ │ Azure Cache │  │   │                     │ Multi-AZ    │  │Redis (cold)  │   │
│  │ Registry (ACR)   │        │ Flexible    │ │ for Redis   │  │   │                     │ (standby)   │  └──────────────┘   │
│  └──────────────────┘        │ Zone-redund.│ │ (TLS 1.2)   │  │   │                     └──────▲──────┘                     │
│                              └───────┬─────┘ └─────────────┘  │   │                            │                            │
│  ┌──────────────────┐                │                        │   │  ┌──────────────────┐      │                            │
│  │ Azure Key Vault  │◄── secrets ────┼─ read via Managed ID   │   │  │ AWS Secrets Mgr  │      │                            │
│  │ (written by TF)  │                │                        │   │  │ (written by TF)  │      │                            │
│  └──────────────────┘                │                        │   │  └──────────────────┘      │                            │
└──────────────────────────────────────┼────────────────────────┘   │  ┌──────────────────┐      │                            │
                                       │                            │  │ S3 backup bucket │◄─────┼── nightly pg_dump + WAL    │
                                       │  logical replication       │  │ (KMS, versioned) │      │                            │
                                       └──────────────(pglogical, TLS / VPN)───────────────────────┘                            │
                                                                    └────────────────────────────────────────────────────────┘

      Logs (HEC)                                          Logs (HEC)
   Azure Django ───────────────────►  ┌───────────────────────────┐  ◄────────────────── AWS Django
                                      │   SPLUNK (Cloud/Enterprise)│
                                      │  index=nextwatt          │──► Alerts ► On-call (email/Teams/PagerDuty)
                                      │  dashboards + alerts      │
                                      └───────────────────────────┘

   Terraform (IaC):  infra/terraform/azure  ──► creates Azure resources + secrets
                     infra/terraform/aws    ──► creates AWS DR resources + secrets
```

### 2.2 Same diagram in Mermaid (renders on GitHub / Azure DevOps)

```mermaid
flowchart TB
    U[Users / Operators] --> DNS[Route 53 failover DNS<br/>health check /api/health/]
    DNS -->|primary| FE
    DNS -.->|secondary on failure| ALB

    subgraph AZ[Azure - Primary]
      FE[App Service: Nginx + AngularJS] --> BE[App Service: Django + DRF]
      ACR[Container Registry] -.pull.-> FE
      ACR -.pull.-> BE
      BE --> PG[(PostgreSQL Flexible Server<br/>zone redundant)]
      BE --> RD[(Azure Cache for Redis)]
      KV[Key Vault] -->|managed identity| BE
    end

    subgraph AW[AWS - Disaster Recovery]
      ALB[ALB] --> ECS[ECS Fargate: Django]
      ECS --> RDS[(RDS PostgreSQL Multi-AZ)]
      ECS --> EC[(ElastiCache Redis)]
      SM[Secrets Manager] --> ECS
      S3[(S3 backups)]
    end

    PG ==>|logical replication| RDS
    PG -->|nightly dump + WAL| S3
    BE -->|HEC| SPL[Splunk]
    ECS -->|HEC| SPL
    TF[Terraform] -.creates.-> AZ
    TF -.creates.-> AW
```

### 2.3 Request flow

1. Browser loads AngularJS from Nginx (frontend App Service).
2. AngularJS calls `/api/...`. Nginx / App Service routes it to Django.
3. For `/api/summary/`, Django checks **Redis**. On a miss it queries **PostgreSQL**, then caches the result for 15 s.
4. Writes (create/resolve outage) go to PostgreSQL, invalidate the Redis key and write a log event to **Splunk**.
5. Django reads secrets from **Key Vault** at startup using its managed identity (no passwords in config).

### 2.4 Secrets management (Terraform)

- Terraform generates strong values with `random_password` (DB password, Django `SECRET_KEY`) and builds the Redis connection string from the Redis resource.
- Values are written to **Azure Key Vault** (primary) and **AWS Secrets Manager** (DR). Nothing is committed to Git.
- The backend web app has a **system-assigned managed identity** with *Get/List only* access policy. `config/secrets.py` reads Key Vault first, then falls back to environment variables (for local dev).
- The Splunk HEC token is passed as a sensitive variable: `TF_VAR_splunk_hec_token=... terraform apply`.
- Use a remote, encrypted Terraform state backend (Azure Storage / S3 + DynamoDB lock), because state contains secret values.

### 2.5 Disaster recovery design (Azure → AWS)

| Item | Design |
|---|---|
| Strategy | **Warm standby**: data is always replicated, compute is scaled to 0 until needed |
| RPO | Seconds to minutes (logical replication); worst case 24 h from S3 nightly dump |
| RTO | Target 15–30 minutes |
| Database | Azure PostgreSQL has `wal_level=logical`. AWS RDS subscribes via pglogical over VPN / TLS. Azure physical replicas cannot cross clouds, hence logical replication. |
| Backups | Nightly `pg_dump` + WAL archive to a versioned, KMS-encrypted S3 bucket |
| Cache | Redis is not replicated (it is a cache). It warms itself after failover |
| DNS | Route 53 health-checks `/api/health/` on Azure. After 3 failures (~90 s) it switches to the AWS ALB |
| Secrets | Separate Secrets Manager entries, created by Terraform |
| Logs | Same Splunk index; `source` is `nextwatt-azure` or `nextwatt-aws-dr`, so you see which cloud is serving |

**Failover runbook**

1. Confirm the Azure outage in Splunk and Azure status.
2. Promote RDS: drop the subscription and make the standby writable.
3. Scale ECS service `desired_count` 0 → 3 and set `CLOUD_REGION=aws-dr`.
4. Check `https://<aws-alb>/api/health/` returns 200 (Route 53 will already be routing if the health check failed).
5. Announce the incident. When Azure is back: reverse replication, then fail back in a quiet window.
6. **Test this quarterly.** An untested DR plan is a guess.

### 2.6 Monitoring with Splunk

- Django ships structured logs to Splunk **HEC** (`config/splunk.py`) in a background thread, so it never slows or breaks requests.
- Suggested alerts (`monitoring/splunk/dashboards.spl`): error rate spike, outage-creation flood (possible storm), health-check failures, and no logs from a cloud.
- Also forward Azure Monitor and AWS CloudWatch metrics to Splunk (Splunk Add-on for Microsoft Cloud Services / AWS) for infrastructure-level visibility.

### 2.7 Security

- HTTPS only, TLS 1.2+ for Redis and PostgreSQL (`sslmode=require`).
- Managed identity instead of stored credentials; least-privilege Key Vault access.
- Put PostgreSQL and Redis on private endpoints / VNet integration in production (add to the Terraform).
- Enable MFA for operators and restrict CORS origins (`CORS_ORIGINS`).
- Keep the operational (SCADA) network separate from this web tier.

---

## 3. Project structure

```
nextwatt/
├── README.md
├── docker-compose.yml          # local stack: Postgres, Redis, Django, Nginx, Splunk
├── backend/                    # Django project
│   ├── config/                 # settings, urls, secrets.py (Key Vault), splunk.py (HEC)
│   └── apps/grid/              # models, serializers, views, urls, migrations
├── frontend/                   # AngularJS app + Nginx (templates/ proxies /api to the backend)
├── infra/terraform/
│   ├── azure/                  # RG, Key Vault, PostgreSQL, Redis, ACR, App Services
│   └── aws/                    # RDS, ElastiCache, Secrets Manager, S3, ECS, Route 53
└── monitoring/splunk/          # setup notes + SPL searches
```

## 4. Run locally

```bash
docker compose up --build
docker compose exec backend python manage.py createsuperuser
docker compose exec backend python manage.py test apps.grid
```

- App: http://localhost:8080
- Django admin: http://localhost:8080/admin/
- Log in (for write actions): http://localhost:8080/api-auth/login/
- Splunk: http://localhost:8000 (admin / `ChangeMe123!`)

## 5. Deploy to Azure

```bash
cd infra/terraform/azure
export TF_VAR_splunk_hec_url="https://http-inputs-<stack>.splunkcloud.com/services/collector"
export TF_VAR_splunk_hec_token="<token>"
terraform init && terraform apply

# build and push images
az acr login --name acrnextwattprod
docker build -t acrnextwattprod.azurecr.io/nextwatt-backend:latest  backend  && docker push acrnextwattprod.azurecr.io/nextwatt-backend:latest
docker build -t acrnextwattprod.azurecr.io/nextwatt-frontend:latest frontend && docker push acrnextwattprod.azurecr.io/nextwatt-frontend:latest
```

## 6. Deploy the AWS DR stack

```bash
cd infra/terraform/aws
terraform init
terraform apply -var-file=dr.tfvars   # subnets, security groups, zone, azure fqdn, ALB dns
```

The RDS parameter group already enables `rds.logical_replication` and preloads `pglogical` (reboot required). Then configure pglogical replication from Azure to RDS and push the backend image to ECR.

## 7. Known gaps before production

- Login uses the DRF session login page; replace it with a proper AngularJS login screen or JWT/SSO (Entra ID).
- Add the ECS task/service definition and VPN between Azure and AWS.
- AngularJS 1.x reached end-of-life in Jan 2022. It is used here as requested; plan a migration to modern Angular.
- Add CI/CD (GitHub Actions / Azure DevOps) and automated tests.
