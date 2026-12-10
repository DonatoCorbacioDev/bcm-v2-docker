# Operating the stack locally

Everyday commands, troubleshooting and cleanup for the Docker Compose stack, moved out of the
[README](../README.md) so that it stays a map. Run every command from the `bcm-v2-docker` folder.

## 🎮 Common Commands

### Container Management

```bash
# Start all services
docker compose up -d

# Stop all services (keeps data)
docker compose down

# Stop and remove all data (fresh start)
docker compose down -v

# Restart a specific service
docker compose restart backend
docker compose restart frontend

# Rebuild after code changes
docker compose up -d --build

# Rebuild specific service
docker compose up -d --build backend
```

### Viewing Logs

```bash
# All logs (real-time)
docker compose logs -f

# Last 100 lines from backend
docker compose logs --tail=100 backend

# Follow only errors
docker compose logs -f | grep ERROR

# Export logs to file
docker compose logs > logs.txt
```

### Database Operations

```bash
# Connect to MySQL CLI
docker exec -it bcm-mysql mysql -uroot -p

# Backup database
docker exec bcm-mysql mysqldump -uroot -p bcm > backup.sql

# Restore database
docker exec -i bcm-mysql mysql -uroot -p bcm < backup.sql

# View database size
docker exec bcm-mysql mysql -uroot -p -e "SELECT table_schema AS 'Database', ROUND(SUM(data_length + index_length) / 1024 / 1024, 2) AS 'Size (MB)' FROM information_schema.tables WHERE table_schema='bcm' GROUP BY table_schema;"
```

### Container Shell Access

```bash
# Access backend container shell (Alpine: sh, no bash)
docker exec -it bcm-backend /bin/sh

# Access frontend container shell
docker exec -it bcm-frontend /bin/sh

# Access MySQL container shell
docker exec -it bcm-mysql bash
```

---

## 🐛 Troubleshooting

### Problem: Backend won't start

**Symptoms:**
- `bcm-backend` container exits immediately
- Logs show "Connection refused" or "Access denied"

**Solution:**

```bash
# 1. Check MySQL is running
docker compose ps mysql

# 2. Verify MySQL is healthy (wait 30 seconds after start)
docker compose logs mysql | grep "ready for connections"

# 3. Check environment variables
docker exec bcm-backend printenv | grep DB

# 4. Test MySQL connection from backend container
docker exec -it bcm-mysql mysql -u bcm_user -p bcm   # the client is in the MySQL container, not in the backend's

# 5. Restart backend after MySQL is ready
docker compose restart backend
```

---

### Problem: Frontend can't connect to backend

**Symptoms:**
- Login fails with "Network Error"
- Frontend shows "Failed to fetch"

**Solution:**

```bash
# 1. Verify backend is accessible
curl http://localhost:8090/api/v1/actuator/health

# 2. Check frontend environment variable
docker exec bcm-frontend printenv | grep NEXT_PUBLIC_API_URL

# 3. Verify network connectivity
docker exec bcm-frontend ping bcm-backend

# 4. Check CORS configuration in backend
docker compose logs backend | grep CORS

# 5. Restart frontend
docker compose restart frontend
```

---

### Problem: Port already in use

**Symptoms:**
- `Error: bind: address already in use`

**Solution:**

```bash
# Windows: Find and kill process using port 3000/8090/3307
netstat -ano | findstr :3000
taskkill /PID <PID> /F

# Linux/Mac: Find and kill process
lsof -ti:3000 | xargs kill -9

# Or change ports in docker-compose.yml:
# ports:
#   - "3001:3000"  # Use 3001 instead of 3000
```

---

### Problem: Database schema not created

**Symptoms:**
- Backend logs: "Table 'bcm.users' doesn't exist"

**Solution:**

The schema is created by **Flyway** in the one-shot `migrate` container, which runs before the backend starts (not by MySQL init scripts). If the tables are missing:

```bash
# 1. Check the migration logs
docker compose logs migrate

# 2. Verify MySQL is healthy before backend starts
docker compose logs mysql | grep "ready for connections"

# 3. Restart with a fresh volume (migrate will apply every migration again)
docker compose down -v
docker compose up -d
```

---

### Problem: Changes not reflected after rebuild

**Symptoms:**
- Code changes don't appear after `docker compose up --build`

**Solution:**

```bash
# Full rebuild without cache
docker compose build --no-cache backend
docker compose up -d

# Or remove everything and rebuild
docker compose down -v --rmi all
docker compose up -d --build
```

---

### Problem: Out of memory / containers crashing

**Symptoms:**
- Containers exit with code 137 or 143
- Docker Desktop shows high memory usage

**Solution:**

1. **Increase Docker memory limit:**
   - Docker Desktop → Settings → Resources → Memory → Set to 6GB+

2. **Limit container resources in docker-compose.yml:**

```yaml
backend:
  deploy:
    resources:
      limits:
        memory: 2G
      reservations:
        memory: 1G
```

3. **Clean up unused resources:**

```bash
# Remove unused images, containers, volumes
docker system prune -a --volumes

# Check disk usage
docker system df
```

---

### Problem: JWT token errors

**Symptoms:**
- Backend logs: "DecodingException: Illegal base64 character"
- Login returns 401 Unauthorized

**Solution:**

```bash
# 1. Verify JWT_SECRET is base64 encoded
docker exec bcm-backend printenv JWT_SECRET

# 2. Generate new valid key
openssl rand -base64 64

# 3. Update .env file with new key

# 4. Restart backend
docker compose restart backend
```

---

## 🔧 Development Workflow

### Making Code Changes

**Backend changes:**

```bash
# 1. Edit code in bcm-v2-backend/src/...

# 2. Rebuild and restart backend
docker compose up -d --build backend

# 3. View logs for errors
docker compose logs -f backend
```

**Frontend changes:**

```bash
# 1. Edit code in bcm-v2-frontend/app/... or components/...

# 2. Rebuild and restart frontend
docker compose up -d --build frontend

# 3. View logs
docker compose logs -f frontend
```

**Hot reload alternative (faster development):**

For rapid development, run services locally instead of in Docker:

```bash
# Terminal 1: MySQL only in Docker
docker compose up -d mysql

# Terminal 2: Backend locally
cd ../bcm-v2-backend
mvn spring-boot:run

# Terminal 3: Frontend locally
cd ../bcm-v2-frontend
npm run dev
```

---

## 🧹 Cleanup

### Remove containers but keep data

```bash
docker compose down
```

### Remove containers AND all data (fresh start)

```bash
docker compose down -v
```

### Remove everything including images

```bash
docker compose down -v --rmi all
```

### Complete Docker cleanup (all projects)

```bash
# ⚠️ WARNING: This removes ALL Docker resources on your machine

# Stop all running containers
docker stop $(docker ps -aq)

# Remove all containers
docker rm $(docker ps -aq)

# Remove all images
docker rmi $(docker images -q)

# Remove all volumes
docker volume prune -a

# Remove all networks
docker network prune

# Clean build cache
docker builder prune -a
```
