# FocusNest - study timer & challenges

A mobile study-time tracker inspired by the *concept* of Lilo - Study Timer & Challenges (not affiliated with it; no code, logo or assets were copied). Built as a university project following a "cahier des charges" for a **self-hosted** app: everything runs on your own machine, with no cloud service.

## Features (implemented)

| Area | What works |
|---|---|
| Accounts | Register / login (email or username), JWT, BCrypt-hashed passwords, profile edit, privacy switch (public leaderboard visibility), account deletion |
| Study timer | Focus (target), Pomodoro (work + 5 min break) and Stopwatch; start / pause / resume / stop; subject; **server-side timestamps**, so a session survives closing or restarting the app |
| Anti-cheat | Sessions under 30 s are not counted, negative / inconsistent durations rejected, one active session per user |
| Statistics | Total / today / week / month, session count, average, streak, 7-day chart, 35-day heatmap, per-subject breakdown, history |
| Gamification | XP, levels, badges (First Step, Focus Master, Night Owl, Consistency, Study Champion) |
| Challenges | Time Goal, Speed Race, Ranking Battle, Streak Challenge; create, join by code, ranking (auto-refresh every 10 s) |
| Leaderboard | Weekly ranking |
| UI | Material 3, dark / light mode, 5 colour themes, ring-based home and timer screens |
| Backend | REST API, Swagger, SignalR hub, rate limiting, Docker Compose, Nginx reverse proxy, backup script |

### Not implemented yet (roadmap)
Friends and activity feed, Study Rooms and chat, planner / tasks, ambient sounds, Google / Apple sign-in, Redis cache, FR / AR translations, offline event queue, system push notifications (only in-app alerts), HTTPS termination, automated tests, CI/CD, AI coach. The SignalR hub exists on the server but the app currently refreshes by polling.

## Architecture

```
 Flutter app (Android / iOS)
        |  HTTP (REST + JWT)
        v
 Nginx :8080  -->  ASP.NET Core 8 API  -->  PostgreSQL 16
                     |- Swagger (/swagger, optional)
                     |- SignalR hub (/hubs/live)
```

Tech: Flutter / Dart, ASP.NET Core 8 (minimal API, EF Core, Npgsql), PostgreSQL, SignalR, JWT, BCrypt, Docker Compose, Nginx.

## Repository layout

```
app/                  Flutter mobile app (lib/main.dart, pubspec.yaml, android/, ios/)
backend/              ASP.NET Core API (Program.cs, Dockerfile)
nginx/default.conf    reverse proxy + security headers
scripts/backup.sh     PostgreSQL backup
docker-compose.yml    db + api + nginx
.env.example          template for your secrets (copy to .env)
```

## Run it on your own machine

### 1. Requirements
- [Git](https://git-scm.com/downloads)
- [Docker Desktop](https://www.docker.com/products/docker-desktop/) (running)
- [Flutter SDK](https://docs.flutter.dev/get-started/install) + Android Studio (Android SDK, command-line tools, NDK) - only for the mobile app
- Android phone with USB debugging, or an Android emulator

### 2. Get the code
```
git clone https://github.com/mad-liberator/FocusNest.git
cd FocusNest
```

### 3. Create your secrets
```
cp .env.example .env          # Windows: copy .env.example .env
```
Edit `.env` and set **your own** long random values. Letters and digits only:
```
# PowerShell
-join ((48..57)+(65..90)+(97..122) | Get-Random -Count 48 | % {[char]$_})
# macOS / Linux
openssl rand -hex 32
```
`docker compose` refuses to start if `DB_PASSWORD` or `JWT_KEY` is missing. This is on purpose, so the server can never run with a default password.

### 4. Start the server
```
docker compose up -d --build
```
Check it: open http://localhost:8080/health, which should return `{"ok":true,...}`. If `ENABLE_SWAGGER=true`, the API docs are at http://localhost:8080/swagger.

### 5. Run the mobile app
```
cd app
flutter pub get
flutter run
```
On the login screen, enter the **Server URL**:

| Where the app runs | Server URL |
|---|---|
| Android emulator | `http://10.0.2.2:8080` |
| Real phone, same Wi-Fi as the PC | `http://<PC-LAN-IP>:8080` (find it with `ipconfig` / `ifconfig`) |
| Phone on another network | your tunnel / VPN address (see below) |

Then tap **Create an account**. Data is saved in the PostgreSQL container on the server machine.

If the phone cannot reach the server, allow the port in Windows Firewall (PowerShell as Administrator):
```
New-NetFirewallRule -DisplayName "FocusNest 8080" -Direction Inbound -Protocol TCP -LocalPort 8080 -Action Allow -Profile Any
```

### 6. Build an APK to share
```
cd app
flutter build apk --release
```
Output: `app/build/app/outputs/flutter-apk/app-release.apk`. Anyone with this APK plus your Server URL can register and use the app (Android only). The release build is signed with the debug key, so it is fine for demos but not for the Play Store.

## Using it from another network
The data always stays in the PostgreSQL container on your PC, which must be on with Docker running.
- **Cloudflare quick tunnel** (easy, temporary HTTPS link): `winget install Cloudflare.cloudflared`, then `cloudflared tunnel --url http://localhost:8080`, and use the printed `https://...trycloudflare.com` address as Server URL.
- **Tailscale VPN** (recommended by the spec): install it on the PC and phones and use the `100.x.y.z` address.
- Avoid router port forwarding. When the server is reachable from the Internet, set `ENABLE_SWAGGER=false` and use strong secrets.

## API overview

| Method | Endpoint | Purpose |
|---|---|---|
| POST | `/api/auth/register`, `/api/auth/login` | Sign up / sign in (rate limited) |
| GET / PUT / DELETE | `/api/users/profile` | Profile, edit, delete account |
| GET | `/api/sessions/active` | Recover the running session |
| POST | `/api/sessions/start`, `/pause`, `/resume`, `/stop` | Session lifecycle |
| GET | `/api/sessions/history` | Last 50 sessions |
| GET | `/api/statistics/dashboard?tz=<minutes>` | Stats, streak, badges, heatmap data |
| GET | `/api/leaderboard/weekly` | Weekly ranking |
| POST / GET | `/api/challenges` | Create / list challenges |
| POST | `/api/challenges/{id}/join`, `/api/challenges/join-code` | Join by id or code |
| GET | `/api/challenges/{id}/ranking` | Challenge ranking |
| GET | `/health` | Health check |
| WS | `/hubs/live` | SignalR events (`session`, `leaderboard`) |

## Database
PostgreSQL tables (created automatically at first start by EF Core): `Users`, `Sessions`, `Challenges`, `Participants`, `Achievements`. Statistics, streaks and rankings are computed from validated sessions.

Inspect the data:
```
docker compose exec db psql -U focus -d focusnest -c "\dt"
docker compose exec db psql -U focus -d focusnest -c "SELECT \"Username\", \"Xp\" FROM \"Users\";"
```
Backup: `sh scripts/backup.sh`. Restore: `docker compose exec -T db psql -U focus focusnest < backups/<file>.sql`.

## Business rules
RG01 / RG03 (validated sessions, anti-fraud), RG02 (server is the source of truth for time), RG04 (rankings from validated sessions), RG05 (streak: at least 5 min per day, client time zone taken into account), RG06 (no joining after a challenge ends), RG07 (public / private leaderboard visibility).

## Security
Done:
- No secrets in the repository: `.env` is git-ignored and Compose fails without it.
- Passwords hashed with BCrypt; JWT signed with your own key; the API refuses to start with a weak or placeholder key.
- Rate limiting (stricter on `/api/auth`), strict CORS, Swagger off unless enabled, Nginx security headers, PostgreSQL port not published.

Known limitations (it is a student project):
- Traffic is plain HTTP on your LAN, and the Android / iOS projects allow cleartext traffic for that reason. Use a tunnel or VPN (HTTPS) outside your LAN and remove the cleartext setting for production.
- No e-mail verification, no password reset, no account lockout, no security audit.
- Behind a tunnel all users share one rate-limit bucket.

Found a vulnerability? Open a private security advisory on the repository.

## Troubleshooting

| Problem | Fix |
|---|---|
| `docker compose` says `DB_PASSWORD_missing` | Create `.env` from `.env.example` |
| API cannot log in to the database after you changed `DB_PASSWORD` | PostgreSQL keeps the old password in its volume. Run `docker compose down -v` (**deletes data**) and start again |
| Gradle `UnknownHostException` while downloading | DNS / network issue: switch DNS to 1.1.1.1, use a VPN or hotspot, or download the Gradle zip manually and point `distributionUrl` to it (file name must contain the version) |
| "Minimum supported Gradle version is X" | Use the Gradle version named in the message |
| Gradle fails with only a Java version number | Your JDK is too new / old for Gradle: install JDK 21 and run `flutter config --jdk-dir <path>` |
| NDK not installed | Android Studio, SDK Manager, SDK Tools, install the NDK version from the error |
| `INSTALL_FAILED_USER_RESTRICTED` (Xiaomi / Redmi) | Enable "Install via USB" in Developer options and accept the prompt on the phone |
| Phone cannot reach the server | Same Wi-Fi, correct IP, Docker running, firewall rule above, test `http://<IP>:8080/health` in the phone browser |
| Port 8080 already used | Stop the other program, or change the port mapping in `docker-compose.yml` |

## License
MIT, see [LICENSE](LICENSE).
