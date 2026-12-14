# 🐳 BCM — Docker Orchestration

> The whole BCM stack with one command on your machine, and the same compose files, with a production override and the nightly scripts, on the live server.

[![CI](https://github.com/DonatoCorbacioDev/bcm-v2-docker/actions/workflows/ci.yml/badge.svg)](https://github.com/DonatoCorbacioDev/bcm-v2-docker/actions/workflows/ci.yml)
[![Spring Boot](https://img.shields.io/badge/Spring%20Boot-4.1-brightgreen?logo=spring)](https://spring.io/)
[![Next.js](https://img.shields.io/badge/Next.js-16-black?logo=next.js)](https://nextjs.org/)
[![MySQL](https://img.shields.io/badge/MySQL-8.4_LTS-blue?logo=mysql)](https://www.mysql.com/)
[![Docker](https://img.shields.io/badge/Docker-Ready-2496ED?logo=docker)](https://www.docker.com/)
[![License](https://img.shields.io/badge/License-Custom-blue)](./LICENSE)

---

## 🎯 Overview

This repository holds the **Docker Compose configuration** of BCM, the multi-tenant contracts manager:

- **On your machine** — `docker compose up` builds and starts MySQL, Redis, the backend API, the web app and the ML service from the sibling repositories; a one-shot `migrate` container applies the schema before the backend starts
- **In production** — the same file plus [`docker-compose.prod.yml`](./docker-compose.prod.yml), behind Caddy ([`Caddyfile`](./Caddyfile)), with the nightly scripts in [`ops/`](./ops): encrypted off-site backups and the public demo reset

Live demo: [bcm.donatocorbacio.dev](https://bcm.donatocorbacio.dev) (`demo` / `BcmDemo#2026`). Screenshots in the [bcm-v2-frontend README](https://github.com/DonatoCorbacioDev/bcm-v2-frontend#-screenshots).

---

## 🏗️ Architecture

### On your machine

```mermaid
flowchart LR
    dev(["Browser<br/>localhost:3000"]) --> fe["frontend<br/>Next.js :3000"]
    fe --> api["backend<br/>Spring Boot :8090"]
    api --> db[("mysql<br/>:3307 on the host")]
    api --> redis[("redis<br/>internal only")]
    api --> clamav["clamav<br/>internal only"]
    api -.->|optional| ml["ml<br/>FastAPI :8000"]
    ml -.->|read only| db
    api -.->|optional, on the host| ollama["Ollama"]
```

### In production

```mermaid
flowchart LR
    internet(["Internet"]) --> caddy["Caddy on the VM<br/>HTTPS, Let's Encrypt"]
    caddy --> fe["frontend"]
    caddy --> api["backend"]
    subgraph data["data on the VM"]
        db[("mysql")]
        files[("uploads volume")]
        redis[("redis")]
    end
    api --> data
    api -->|every upload| clamav["clamav<br/>antivirus"]
    migrate["migrate<br/>schema, then exits"] -->|before the backend| db
    api -->|reading renewal terms| ollama["Ollama on the VM<br/>qwen3:4b"]
    subgraph nightly["cron on the VM, every night"]
        backup["01:15 backup.sh<br/>dump + files, encrypted,<br/>copied off-site and verified"]
        reset["04:15 demo-reset.sh<br/>rebuilds the demo company"]
    end
    backup -.-> data
    backup -.->|encrypted| bucket[("Object storage<br/>daily and weekly")]
    bucket -.->|monthly copy| owner[("Owner's computer<br/>outside the cloud")]
    reset -.->|SQL and the real API| api
    uptime["Uptime monitoring<br/>alerts by email"] -.-> caddy
```

Only Caddy is reachable from outside; the containers listen on `127.0.0.1`. Caddy also keeps the metrics endpoint private.

### Project Structure

```
bcm-v2/
├── bcm-v2-backend/            # Spring Boot REST API (and its Dockerfile)
├── bcm-v2-frontend/           # Next.js web app (and its Dockerfile)
├── bcm-v2-ml/                 # FastAPI ML service, optional
└── bcm-v2-docker/             # 👉 This repository
    ├── docker-compose.yml     # the stack, on your machine
    ├── docker-compose.prod.yml# production overrides: secrets, limits, TLS to MySQL
    ├── Caddyfile              # HTTPS reverse proxy in production
    ├── mysql/ redis/ clamav/  # images: official ones with system packages updated
    ├── ops/                   # backup, demo reset, MySQL and Redis accounts, host settings, smoke tests
    ├── docs/OPERATIONS.md     # everyday commands and troubleshooting
    ├── DISASTER_RECOVERY.md   # rebuilding production from nothing
    ├── INCIDENT_RESPONSE.md   # what to do when something goes wrong
    ├── .env                   # your credentials (git-ignored)
    └── .env.example           # template
```

---

## 📦 Services

| Service | Container Name | Port | Technology | Description |
|---------|----------------|------|------------|-------------|
| **MySQL** | `bcm-mysql` | `3307` (not in production) | MySQL 8.4 LTS (`mysql/Dockerfile`) | Database server with persistent volume |
| **Migrate** | `bcm-migrate` | — | The backend's image | Applies the schema migrations as the owner account, then exits; the backend starts after it |
| **Redis** | `bcm-redis` | internal only | Redis 7.4 (`redis/Dockerfile`: official image, system packages updated) | Backs the distributed login/register rate limiter |
| **ClamAV** | `bcm-clamav` | internal only | ClamAV 1.5 (`clamav/Dockerfile`: official image, system packages updated) | Antivirus for every uploaded file; uploads are refused (503) while it is starting, a minute or two |
| **Backend** | `bcm-backend` | `8090` | Spring Boot 4.1 + Java 21 | REST API with JWT authentication |
| **Frontend** | `bcm-frontend` | `3000` | Next.js 16 + React 19 | Web UI with Tailwind CSS |
| **ML** | `bcm-ml` | `8000` | Python + FastAPI | Optional: the features using it are off in the demo |

**Networks:** three, so each container reaches only what it talks to: `data` (internal, no way out: MySQL and Redis, with the backend and ml), `app` (backend, ml, ClamAV) and `web` (the frontend alone). Every container runs without Linux capabilities beyond the few listed, with a read-only root filesystem — see [SECURITY.md](./SECURITY.md). In production MySQL and ml publish no port.

---

## 🚀 Quick Start

### Prerequisites

Ensure you have installed:
- ✅ [Docker Desktop](https://www.docker.com/products/docker-desktop) (Windows/Mac) or Docker Engine (Linux)
- ✅ [Docker Compose](https://docs.docker.com/compose/install/) (usually included with Docker Desktop)
- ✅ [Git](https://git-scm.com/downloads)
- ✅ `openssl` to generate the JWT secret (bundled with Git for Windows, macOS and most Linux distributions)
- ✅ Minimum 4GB RAM available for Docker
- ✅ 10GB free disk space
- ➖ *Optional:* [Ollama](https://ollama.com/) on the host, only for the AI features, all off in a local run: reading renewal terms from PDFs with `qwen3:4b` (on in production), semantic document search with `nomic-embed-text`, clause analysis with `llama3.2`. The services reach it through `host.docker.internal`. Without it everything else works.

**Verify installation:**

```bash
docker --version          # Should show: Docker version 20.10+
docker compose --version  # Should show: Docker Compose version 2.0+
```

---

### Step 1: Clone All Repositories

**Option A: Clone into a single parent directory (recommended)**

```bash
# Create project directory
mkdir bcm-v2 && cd bcm-v2

# Clone all four repositories: docker-compose.yml builds every service
# from the sibling folders below, it doesn't pull prebuilt images
git clone https://github.com/DonatoCorbacioDev/bcm-v2-backend.git
git clone https://github.com/DonatoCorbacioDev/bcm-v2-frontend.git
git clone https://github.com/DonatoCorbacioDev/bcm-v2-ml.git
git clone https://github.com/DonatoCorbacioDev/bcm-v2-docker.git

# Your structure should now be:
# bcm-v2/
#   ├── bcm-v2-backend/
#   ├── bcm-v2-frontend/
#   ├── bcm-v2-ml/
#   └── bcm-v2-docker/

cd bcm-v2-docker
```

**Option B: Clone separately (adjust paths in docker-compose.yml)**

If you clone repositories in different locations, update the `context` paths in `docker-compose.yml`:

```yaml
backend:
  build:
    context: /path/to/your/bcm-v2-backend  # Update this
    
frontend:
  build:
    context: /path/to/your/bcm-v2-frontend  # Update this

ml:
  build:
    context: /path/to/your/bcm-v2-ml  # Update this
```

---

### Step 2: Configure Environment Variables

**Create your `.env` file from the template:**

```bash
# Copy the example file
cp .env.example .env

# Edit with your credentials (Windows)
notepad .env

# Edit with your credentials (Linux/Mac)
nano .env
# or
vim .env
```

**Minimum required configuration:**

```env
# Database
DB_ROOT_PASSWORD=your_secure_password_here
DB_USERNAME=bcm_user
DB_PASSWORD=your_db_password_here

# JWT (generate with: openssl rand -base64 64)
JWT_SECRET=your_base64_encoded_secret_here
```

Everything else in `.env.example` (mail, ML keys, Stripe) can stay empty for a local run: the related features are simply off.

**Email in a local run:** this stack starts the backend with the `dev` profile, which never sends real email. Every message (registration code, password reset, invites) is written to the backend log instead, e.g. `docker compose logs backend | grep "registration code"`. You don't need to register at all to try BCM: the demo account in [Step 5](#step-5-access-the-application) is created automatically.

**⚠️ IMPORTANT:** 
- Generate a **strong JWT secret** (minimum 256 bits)
- Use **complex passwords** (16+ characters), but keep `@ : / # ?` out of `DB_PASSWORD`: the ML service puts it inside a database URL (`mysql+pymysql://user:password@mysql/...`), where those characters change its meaning
- **NEVER** commit `.env` to Git

---

### Step 3: Start All Services

```bash
# Build and start all containers (first time: 5-10 minutes)
docker compose up -d

# View logs in real-time
docker compose logs -f

# Or view logs for specific service
docker compose logs -f backend
docker compose logs -f frontend
docker compose logs -f mysql
```

**What happens during startup:**

1. 🗄️ MySQL and Redis containers start; MySQL creates the empty `bcm` database
2. 🔧 The backend image builds with Maven; the one-shot **`migrate`** container uses it to apply every Flyway migration, then exits
3. 🚀 The backend starts Spring Boot once `migrate` has finished, and seeds the demo account
4. 🧠 ML service builds and starts FastAPI
5. 🎨 Frontend builds with npm and starts Next.js
6. ✅ All services become healthy

**Expected build time:**
- First build: 5-10 minutes (downloads dependencies)
- Subsequent builds: 1-2 minutes (uses cache)

---

### Step 4: Verify Services

**Check all containers are running:**

```bash
docker compose ps
```

**Expected output:**

```
NAME            STATUS              PORTS
bcm-mysql       Up (healthy)        127.0.0.1:3307->3306/tcp
bcm-redis       Up (healthy)        6379/tcp
bcm-backend     Up (healthy)        127.0.0.1:8090->8090/tcp
bcm-ml          Up (healthy)        127.0.0.1:8000->8000/tcp
bcm-frontend    Up (healthy)        127.0.0.1:3000->3000/tcp
```

**Health checks:**

```bash
# Backend API health
curl http://localhost:8090/api/v1/actuator/health

# Frontend (should return HTML)
curl http://localhost:3000

# ML service health
curl http://localhost:8000/health

# MySQL (uses the client inside the container, nothing to install)
docker exec -it bcm-mysql mysql -u bcm_user -p bcm
```

---

### Step 5: Access the Application

Once all services are running:

| Service | URL | Description |
|---------|-----|-------------|
| 🌐 **Frontend** | [http://localhost:3000](http://localhost:3000) | Web application login page |
| 🔌 **Backend API** | [http://localhost:8090/api/v1](http://localhost:8090/api/v1) | REST API base URL |
| 📚 **Swagger UI** | [http://localhost:8090/api/v1/swagger-ui.html](http://localhost:8090/api/v1/swagger-ui.html) | Interactive API documentation |
| 🩺 **Health Check** | [http://localhost:8090/api/v1/actuator/health](http://localhost:8090/api/v1/actuator/health) | Backend health status |
| 🗄️ **MySQL** | `localhost:3307` | Connect with MySQL Workbench or CLI |

**Demo login:** on a fresh database, `username: demo` / `password: Demo12345!` (ADMIN role). Seeded automatically by the backend on first startup — the `bcm-v2-backend` repo's `DevDataSeeder` (dev profile only, never runs in a `prod` deployment) creates this account because the migration-seeded default admin is intentionally disabled for security (see that repo's `V14__neutralize_default_admin.sql`). Check `docker compose logs backend | grep "Demo account"` if you don't see it — it's a no-op if the account already exists, so it only prints once.

---

## 🎮 Everyday commands and troubleshooting

Logs, database backup and restore, shells, rebuilding after a change, fixing a backend that won't start, freeing a port, a clean start: [docs/OPERATIONS.md](./docs/OPERATIONS.md).

---

## 🌐 Production

How the live demo runs, on one cloud VM:

| | |
|---|---|
| **Start** | `docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d --build` — the override switches the backend to the `prod` profile; every port is already bound to `127.0.0.1` in the base file |
| **HTTPS** | Caddy on the VM, certificates from Let's Encrypt; routes `/api/v1/*` to the backend and the rest to the frontend; the metrics endpoint answers only the private network |
| **Backups** | [`ops/backup/backup.sh`](./ops/backup/backup.sh) every night: database dump and uploaded files, encrypted for a key kept off the server, copied off-site and verified byte by byte; [`restore-test.sh`](./ops/backup/restore-test.sh) proves a backup actually restores |
| **Public demo** | [`ops/demo/demo-reset.sh`](./ops/demo/demo-reset.sh) every night: rebuilds the demo company from `seed-demo-org.sql`, removes its old files, attaches the sample invoices and contract PDF through the real API, and checks the result |
| **ML database account** | [`ops/mysql/create-ml-readonly-user.sh`](./ops/mysql/create-ml-readonly-user.sh), once: the ML service reads through its own account with `SELECT` on three tables only |
| **Backend database account** | [`ops/mysql/create-app-runtime-user.sh`](./ops/mysql/create-app-runtime-user.sh), once: the backend runs with an account that only reads and writes rows (`SELECT`, `INSERT`, `UPDATE`, `DELETE`); `DB_USERNAME`, which can change the schema, is used only by the `migrate` container |
| **Tenant isolation check** | [`ops/smoke/bola_two_orgs.py`](./ops/smoke/bola_two_orgs.py) registers two organizations and two managers on a dev-profile stack and tries every cross-organization and cross-manager access over plain HTTP; it runs in CI on every push. Never against production |
| **Deploy** | `git pull` in the repositories, then rebuild only the services that changed (`up -d --build --no-deps backend`); with a new migration, `migrate` is rebuilt with the backend and runs first; health checks confirm |
| **Recovery** | [DISASTER_RECOVERY.md](./DISASTER_RECOVERY.md), with a copy of the backups outside the cloud provider. Targets: at most 24 hours of data lost, back within half a working day. Restoring the data is rehearsed every month; the whole rebuild on a new VM is written step by step but not yet rehearsed (planned before the first paying customer); [INCIDENT_RESPONSE.md](./INCIDENT_RESPONSE.md) for the first hour of an incident |
| **Monitoring** | External uptime checks on the site and the API, with alerts |

## 🔒 Security Notes

- ✅ Containers run as non-root users (`spring`, `nextjs`, `ml`)
- ✅ In production every secret is a Docker secret (`secrets/`, one file each, git-ignored), never a container environment variable; `.env.example` holds no real values
- ✅ In production only Caddy is exposed, with TLS; containers listen on `127.0.0.1`
- ✅ Health checks and restart policies on every service
- ✅ Encrypted, verified off-site backups; rate limiting on login and registration (Redis)
- ✅ Every uploaded file scanned by ClamAV before the backend reads or stores it; Caddy refuses API bodies over 11 MB
- ⚠️ Still open: no secrets manager (Vault, KMS), a single VM (no orchestration, no failover) — see [SECURITY.md](./SECURITY.md)

## ⚖️ Third-party licences

Checked with Trivy's licence scanner on 2026-12-14, on the backend's SBOM, the frontend's
`package-lock.json` and the built ML image. This is an engineering check, not a legal opinion.

- **No AGPL or SSPL code in BCM's own services**, the licences that would require publishing
  the source of a service offered over the network. Most libraries are MIT, Apache-2.0 or BSD.
- **LGPL, MPL and EPL libraries** (for example libvips, the image library `sharp` brings in
  the `@img/sharp-libvips-*` packages, while `sharp` itself is Apache-2.0; Logback, OpenPDF,
  `certifi`) are used unmodified, as separate libraries; several are dual-licensed and the
  permissive option applies.
- **The operating-system packages** inside the images (Alpine, Debian, Oracle Linux for
  MySQL) are largely GPL: they
  are the base system the services run on, not linked into BCM's code.
- **MySQL Connector/J is GPL-2.0 with the Universal FOSS Exception.** BCM is not open source,
  so the exception does not apply; the GPL's conditions apply when the software is
  distributed, and BCM runs as a hosted service. Selling BCM for installation on a
  customer's own servers would change this: the MariaDB Connector/J (LGPL) works with MySQL
  and would replace it.
- **Redis 7.4 is under RSALv2 / SSPLv1** (the user picks one), not an open-source licence.
  Using it inside an application, as BCM does, is allowed under both. Offering Redis itself
  as a service to others is not allowed under RSALv2, and under SSPLv1 requires publishing
  the source of the whole service.
- **Kept out on purpose:** XGBoost is not in the ML image (it pulled a proprietary NVIDIA
  library for GPUs the server does not have), and the SpotBugs tools are not in the backend
  jar; both are needed only to build or train.

To run the check again (from the folder that holds the four repositories, with each built):

```bash
TRIVY=aquasec/trivy:0.76.1
# Backend: the SBOM every build writes
docker run --rm -v "$PWD/bcm-v2-backend/target/classes/META-INF/sbom:/sbom:ro" $TRIVY \
  sbom --scanners license /sbom/application.cdx.json
# Frontend: the npm lock file
docker run --rm -v "$PWD/bcm-v2-frontend:/src:ro" $TRIVY \
  fs --scanners license --skip-dirs /src/.next /src
# ML service and any other image: what actually ships, system packages included
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock $TRIVY \
  image --scanners license bcm-v2-docker-ml
```

Add `--severity CRITICAL,HIGH` to see only the licences Trivy classes as restricted or
forbidden.

---

## 📚 Additional Resources

### Related Repositories

- **Backend:** [bcm-v2-backend](https://github.com/DonatoCorbacioDev/bcm-v2-backend) - Spring Boot REST API, with the product story and the architecture
- **Frontend:** [bcm-v2-frontend](https://github.com/DonatoCorbacioDev/bcm-v2-frontend) - Next.js web application
- **ML service:** [bcm-v2-ml](https://github.com/DonatoCorbacioDev/bcm-v2-ml) - FastAPI service (switched off, being redone) and the research behind the AI reading of renewal terms

### Documentation

- [Docker Compose Documentation](https://docs.docker.com/compose/)
- [Spring Boot Docker Guide](https://spring.io/guides/topicals/spring-boot-docker/)
- [Next.js Docker Deployment](https://nextjs.org/docs/deployment#docker-image)

---

## 👨‍💻 About

**Author:** Donato Corbacio  
**Email:** donatocorbacio92@gmail.com  
**LinkedIn:** [linkedin.com/in/donato-corbacio](https://www.linkedin.com/in/donato-corbacio/)  
**GitHub:** [@DonatoCorbacioDev](https://github.com/DonatoCorbacioDev)

---

## 📄 License

This project is licensed under a **Custom Non-Commercial License** - see the [LICENSE](./LICENSE) file for full details.

> **This project itself is NOT open source.** It is published as a personal portfolio project under a custom restrictive license. See [LICENSE](./LICENSE) for details.

- ✅ Available for educational and portfolio purposes
- ✅ Free to review and learn from
- ❌ Commercial use prohibited without permission

For commercial licensing: donatocorbacio92@gmail.com

---

## 🙏 Acknowledgments

Thanks to:
- Docker and Docker Compose teams
- Spring Boot and Next.js communities
- MySQL and open-source contributors

---

**⭐ If you're a recruiter or technical reviewer**, this Docker setup demonstrates:
- Multi-service orchestration (MySQL, backend, frontend, ML) with health checks and dependency ordering
- Non-root containers and Docker secrets in production (files in `/run/secrets`, never environment variables)
- Schema migrations in their own one-shot container (Flyway), before the backend starts
- Named volumes for data persistence across `docker compose down`

The base compose file is meant for your machine; production adds `docker-compose.prod.yml`, Caddy and the `ops/` scripts (see [Production](#-production)). What is still open is listed in `SECURITY.md`.

**💬 Questions?** Open an issue or reach out via email!
