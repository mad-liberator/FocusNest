using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using System.Text;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;
using Microsoft.AspNetCore.RateLimiting;
using System.Threading.RateLimiting;

var b = WebApplication.CreateBuilder(args);
var jwtKey = b.Configuration["Jwt:Key"] ?? "";
if (jwtKey.Length < 32 || jwtKey.Contains("CHANGE_ME"))
    throw new InvalidOperationException("Jwt:Key must be a random string of at least 32 characters (see .env.example)");
b.Services.AddDbContext<Db>(o => o.UseNpgsql(b.Configuration.GetConnectionString("Default")));
b.Services.AddSignalR();
b.Services.AddCors(o => o.AddDefaultPolicy(p => p.WithOrigins("http://localhost").AllowAnyHeader().AllowAnyMethod()));
b.Services.AddAuthentication(JwtBearerDefaults.AuthenticationScheme).AddJwtBearer(o =>
{
    o.TokenValidationParameters = new TokenValidationParameters
    {
        ValidateIssuer = false, ValidateAudience = false, ValidateIssuerSigningKey = true,
        IssuerSigningKey = new SymmetricSecurityKey(Encoding.UTF8.GetBytes(jwtKey))
    };
    o.Events = new JwtBearerEvents
    {
        OnMessageReceived = ctx =>
        {
            var t = ctx.Request.Query["access_token"];
            if (!string.IsNullOrEmpty(t) && ctx.HttpContext.Request.Path.StartsWithSegments("/hubs")) ctx.Token = t;
            return Task.CompletedTask;
        }
    };
});
b.Services.AddAuthorization();
b.Services.AddRateLimiter(o =>
{
    o.RejectionStatusCode = 429;
    o.GlobalLimiter = PartitionedRateLimiter.Create<HttpContext, string>(ctx =>
    {
        var ip = ctx.Request.Headers["X-Forwarded-For"].FirstOrDefault() ?? ctx.Connection.RemoteIpAddress?.ToString() ?? "unknown";
        var isAuth = ctx.Request.Path.StartsWithSegments("/api/auth");
        return RateLimitPartition.GetFixedWindowLimiter((isAuth ? "auth:" : "all:") + ip, _ => new FixedWindowRateLimiterOptions
        { PermitLimit = isAuth ? 30 : 600, Window = TimeSpan.FromMinutes(1), QueueLimit = 0 });
    });
});
b.Services.AddEndpointsApiExplorer();
b.Services.AddSwaggerGen();

var app = b.Build();
using (var scope = app.Services.CreateScope())
{
    var db0 = scope.ServiceProvider.GetRequiredService<Db>();
    for (var i = 0; i < 30; i++)
    {
        try { db0.Database.EnsureCreated(); break; } catch { Thread.Sleep(2000); }
    }
}
app.UseCors();
app.UseRateLimiter();
if (app.Configuration.GetValue<bool>("Swagger:Enabled"))
{
    app.UseSwagger();
    app.UseSwaggerUI();
}
app.UseAuthentication();
app.UseAuthorization();
app.MapHub<LiveHub>("/hubs/live");
app.MapGet("/health", () => Results.Ok(new { ok = true, time = DateTime.UtcNow }));

Guid Uid(ClaimsPrincipal p) => Guid.Parse(p.FindFirst("uid")!.Value);
string Token(User usr)
{
    var jwt = new JwtSecurityToken(
        claims: new[] { new Claim("uid", usr.Id.ToString()), new Claim("name", usr.Username) },
        expires: DateTime.UtcNow.AddDays(30),
        signingCredentials: new SigningCredentials(new SymmetricSecurityKey(Encoding.UTF8.GetBytes(jwtKey)), SecurityAlgorithms.HmacSha256));
    return new JwtSecurityTokenHandler().WriteToken(jwt);
}
object Prof(User x) => new { x.Username, x.Email, x.FirstName, x.LastName, x.Country, x.IsPublic, x.Xp, level = x.Xp / 100 + 1 };
object Dto(Session x) => new { x.Id, x.Subject, x.Mode, x.TargetSec, x.Status, elapsedSec = (int)x.Elapsed(DateTime.UtcNow) };
int Streak(IEnumerable<Session> ss, int tz)
{
    var days = ss.GroupBy(x => x.StartedAt.AddMinutes(tz).Date).Where(g => g.Sum(x => x.DurationSec) >= Cfg.StreakSec).Select(g => g.Key).ToHashSet();
    var d = DateTime.UtcNow.AddMinutes(tz).Date;
    if (!days.Contains(d)) d = d.AddDays(-1);
    var n = 0;
    while (days.Contains(d)) { n++; d = d.AddDays(-1); }
    return n;
}

var api = app.MapGroup("/api");

// ---------- AUTH
api.MapPost("/auth/register", async (Db db, RegisterReq r) =>
{
    if (string.IsNullOrWhiteSpace(r.Username) || string.IsNullOrWhiteSpace(r.Email) || (r.Password ?? "").Length < 6)
        return Results.BadRequest(new { error = "Username, email and password (min 6 chars) are required" });
    var email = r.Email.Trim().ToLowerInvariant();
    var uname = r.Username.Trim();
    if (await db.Users.AnyAsync(x => x.Email == email || x.Username.ToLower() == uname.ToLower()))
        return Results.Conflict(new { error = "Username or email already used" });
    var usr = new User
    {
        Username = uname, Email = email, PasswordHash = BCrypt.Net.BCrypt.HashPassword(r.Password),
        FirstName = r.FirstName ?? "", LastName = r.LastName ?? "", Country = r.Country ?? ""
    };
    db.Users.Add(usr);
    await db.SaveChangesAsync();
    return Results.Ok(new { token = Token(usr), username = usr.Username });
});
api.MapPost("/auth/login", async (Db db, LoginReq r) =>
{
    var l = (r.Login ?? "").Trim().ToLowerInvariant();
    var usr = await db.Users.FirstOrDefaultAsync(x => x.Email == l || x.Username.ToLower() == l);
    if (usr == null || !BCrypt.Net.BCrypt.Verify(r.Password ?? "", usr.PasswordHash))
        return Results.Json(new { error = "Invalid credentials" }, statusCode: 401);
    return Results.Ok(new { token = Token(usr), username = usr.Username });
});

var auth = api.MapGroup("").RequireAuthorization();

// ---------- PROFILE
auth.MapGet("/users/profile", async (Db db, ClaimsPrincipal p) =>
{
    var usr = await db.Users.FindAsync(Uid(p));
    return usr == null ? Results.NotFound() : Results.Ok(Prof(usr));
});
auth.MapPut("/users/profile", async (Db db, ClaimsPrincipal p, ProfileReq r) =>
{
    var usr = await db.Users.FindAsync(Uid(p));
    if (usr == null) return Results.NotFound();
    usr.FirstName = r.FirstName ?? usr.FirstName;
    usr.LastName = r.LastName ?? usr.LastName;
    usr.Country = r.Country ?? usr.Country;
    usr.IsPublic = r.IsPublic ?? usr.IsPublic;
    await db.SaveChangesAsync();
    return Results.Ok(Prof(usr));
});
auth.MapDelete("/users/profile", async (Db db, ClaimsPrincipal p) =>
{
    var id = Uid(p);
    var mine = await db.Challenges.Where(x => x.CreatorId == id).Select(x => x.Id).ToListAsync();
    db.Participants.RemoveRange(db.Participants.Where(x => x.UserId == id || mine.Contains(x.ChallengeId)));
    db.Challenges.RemoveRange(db.Challenges.Where(x => x.CreatorId == id));
    db.Sessions.RemoveRange(db.Sessions.Where(x => x.UserId == id));
    db.Achievements.RemoveRange(db.Achievements.Where(x => x.UserId == id));
    db.Users.RemoveRange(db.Users.Where(x => x.Id == id));
    await db.SaveChangesAsync();
    return Results.Ok(new { deleted = true });
});

// ---------- SESSIONS (server = source of truth, timestamps based)
auth.MapGet("/sessions/active", async (Db db, ClaimsPrincipal p) =>
{
    var id = Uid(p);
    var s = await db.Sessions.FirstOrDefaultAsync(x => x.UserId == id && (x.Status == "running" || x.Status == "paused"));
    return Results.Ok(new { active = s == null ? null : Dto(s) });
});
auth.MapPost("/sessions/start", async (Db db, ClaimsPrincipal p, StartReq r, IHubContext<LiveHub> hub) =>
{
    var id = Uid(p);
    var act = await db.Sessions.FirstOrDefaultAsync(x => x.UserId == id && (x.Status == "running" || x.Status == "paused"));
    if (act != null) return Results.Json(new { error = "A session is already active", active = Dto(act) }, statusCode: 409);
    var mode = (r.Mode ?? "focus").ToLowerInvariant();
    if (mode != "focus" && mode != "pomodoro" && mode != "stopwatch") mode = "focus";
    var s = new Session
    {
        UserId = id, Mode = mode, Subject = string.IsNullOrWhiteSpace(r.Subject) ? "General" : r.Subject.Trim(),
        TargetSec = Math.Clamp(r.TargetSec, 0, 43200), StartedAt = DateTime.UtcNow, Status = "running"
    };
    db.Sessions.Add(s);
    await db.SaveChangesAsync();
    await hub.Clients.All.SendAsync("session", new { userId = id, status = "running" });
    return Results.Ok(Dto(s));
});
auth.MapPost("/sessions/pause", async (Db db, ClaimsPrincipal p) =>
{
    var id = Uid(p);
    var s = await db.Sessions.FirstOrDefaultAsync(x => x.UserId == id && x.Status == "running");
    if (s == null) return Results.BadRequest(new { error = "No running session" });
    s.PausedAt = DateTime.UtcNow; s.Status = "paused";
    await db.SaveChangesAsync();
    return Results.Ok(Dto(s));
});
auth.MapPost("/sessions/resume", async (Db db, ClaimsPrincipal p) =>
{
    var id = Uid(p);
    var s = await db.Sessions.FirstOrDefaultAsync(x => x.UserId == id && x.Status == "paused");
    if (s == null) return Results.BadRequest(new { error = "No paused session" });
    s.PausedSec += (DateTime.UtcNow - s.PausedAt!.Value).TotalSeconds;
    s.PausedAt = null; s.Status = "running";
    await db.SaveChangesAsync();
    return Results.Ok(Dto(s));
});
auth.MapPost("/sessions/stop", async (Db db, ClaimsPrincipal p, StopReq r, IHubContext<LiveHub> hub) =>
{
    var id = Uid(p);
    var s = await db.Sessions.FirstOrDefaultAsync(x => x.UserId == id && (x.Status == "running" || x.Status == "paused"));
    if (s == null) return Results.BadRequest(new { error = "No active session" });
    var now = DateTime.UtcNow;
    s.EndedAt = s.Status == "paused" ? (s.PausedAt ?? now) : now;
    s.Status = "done";
    var dur = (int)s.Elapsed(now);
    s.DurationSec = Math.Max(0, dur);
    s.Counted = dur >= Cfg.MinValidSec && dur <= 43200 && s.EndedAt >= s.StartedAt;   // RG01 / RG03
    var usr = (await db.Users.FindAsync(id))!;
    var xp = s.Counted ? dur / 60 : 0;
    usr.Xp += xp;
    await db.SaveChangesAsync();

    var newBadges = new List<string>();
    if (s.Counted)
    {
        var tz = r?.Tz ?? 0;
        var have = await db.Achievements.Where(x => x.UserId == id).Select(x => x.Code).ToListAsync();
        var all = await db.Sessions.Where(x => x.UserId == id && x.Counted).ToListAsync();
        var total = all.Sum(x => x.DurationSec);
        var night = all.Count(x => { var h = x.StartedAt.AddMinutes(tz).Hour; return h >= 22 || h < 5; });
        var earned = new List<string>();
        if (all.Count >= 1) earned.Add("first_step");
        if (total >= 36000) earned.Add("focus_master");
        if (night >= 5) earned.Add("night_owl");
        if (Streak(all, tz) >= 7) earned.Add("consistency");
        if (total >= 360000) earned.Add("study_champion");
        foreach (var code in earned.Where(e => !have.Contains(e)))
        {
            db.Achievements.Add(new Achievement { UserId = id, Code = code });
            newBadges.Add(Cfg.Badges[code]);
        }
        if (newBadges.Count > 0) await db.SaveChangesAsync();
    }
    await hub.Clients.All.SendAsync("leaderboard");
    return Results.Ok(new { counted = s.Counted, durationSec = s.DurationSec, xpGained = xp, newBadges });
});
auth.MapGet("/sessions/history", async (Db db, ClaimsPrincipal p) =>
{
    var id = Uid(p);
    var l = await db.Sessions.Where(x => x.UserId == id && x.Status == "done").OrderByDescending(x => x.StartedAt).Take(50).ToListAsync();
    return Results.Ok(l.Select(x => new { x.Id, x.Subject, x.Mode, x.StartedAt, x.DurationSec, x.Counted }));
});

// ---------- STATISTICS
auth.MapGet("/statistics/dashboard", async (Db db, ClaimsPrincipal p, int? tz) =>
{
    var id = Uid(p);
    var off = tz ?? 0;
    var usr = (await db.Users.FindAsync(id))!;
    var all = await db.Sessions.Where(x => x.UserId == id && x.Counted).ToListAsync();
    var today = DateTime.UtcNow.AddMinutes(off).Date;
    var weekStart = today.AddDays(-(((int)today.DayOfWeek + 6) % 7));
    var monthStart = new DateTime(today.Year, today.Month, 1);
    int Since(DateTime from) => all.Where(x => x.StartedAt.AddMinutes(off) >= from).Sum(x => x.DurationSec);
    var days = Enumerable.Range(0, 35).Reverse().Select(i =>
    {
        var d = today.AddDays(-i);
        return new { date = d.ToString("yyyy-MM-dd"), sec = all.Where(x => x.StartedAt.AddMinutes(off).Date == d).Sum(x => x.DurationSec) };
    }).ToList();
    var subjects = all.GroupBy(x => x.Subject).Select(g => new { subject = g.Key, sec = g.Sum(x => x.DurationSec) }).OrderByDescending(x => x.sec).Take(8).ToList();
    var badges = (await db.Achievements.Where(x => x.UserId == id).ToListAsync()).Select(x => new { x.Code, name = Cfg.Badges.GetValueOrDefault(x.Code, x.Code), at = x.At }).ToList();
    var total = all.Sum(x => x.DurationSec);
    return Results.Ok(new
    {
        totalSec = total, todaySec = Since(today), weekSec = Since(weekStart), monthSec = Since(monthStart),
        sessions = all.Count, avgSec = all.Count == 0 ? 0 : total / all.Count, streak = Streak(all, off),
        usr.Xp, level = usr.Xp / 100 + 1, goalSec = 3600, days, subjects, badges
    });
});

// ---------- LEADERBOARD
auth.MapGet("/leaderboard/weekly", async (Db db, ClaimsPrincipal p) =>
{
    var me = Uid(p);
    var now = DateTime.UtcNow.Date;
    var ws = now.AddDays(-(((int)now.DayOfWeek + 6) % 7));
    var sums = await db.Sessions.Where(x => x.Counted && x.StartedAt >= ws).GroupBy(x => x.UserId)
        .Select(g => new { UserId = g.Key, Sec = g.Sum(x => x.DurationSec) }).ToListAsync();
    var ids = sums.Select(x => x.UserId).ToList();
    var users = await db.Users.Where(x => ids.Contains(x.Id)).ToDictionaryAsync(x => x.Id);
    var rows = sums.Where(x => users[x.UserId].IsPublic || x.UserId == me).OrderByDescending(x => x.Sec).Take(50)  // RG07
        .Select((x, i) => new { rank = i + 1, username = users[x.UserId].Username, sec = x.Sec, isMe = x.UserId == me });
    return Results.Ok(rows);
});

// ---------- CHALLENGES
auth.MapPost("/challenges", async (Db db, ClaimsPrincipal p, ChallengeReq r) =>
{
    var id = Uid(p);
    var type = (r.Type ?? "timegoal").ToLowerInvariant();
    if (!new[] { "timegoal", "speedrace", "ranking", "streak" }.Contains(type)) type = "timegoal";
    if (string.IsNullOrWhiteSpace(r.Name)) return Results.BadRequest(new { error = "Name required" });
    var days = Math.Clamp(r.Days, 1, 365);
    var c = new Challenge
    {
        Name = r.Name.Trim(), Type = type, CreatorId = id, TargetMinutes = Math.Max(1, r.TargetMinutes), DurationDays = days,
        Code = Guid.NewGuid().ToString("N")[..6].ToUpperInvariant(), StartsAt = DateTime.UtcNow, EndsAt = DateTime.UtcNow.AddDays(days)
    };
    db.Challenges.Add(c);
    db.Participants.Add(new Participant { ChallengeId = c.Id, UserId = id });
    await db.SaveChangesAsync();
    return Results.Ok(new { c.Id, c.Code });
});
auth.MapGet("/challenges", async (Db db, ClaimsPrincipal p) =>
{
    var id = Uid(p);
    var cs = await db.Challenges.Where(x => x.EndsAt > DateTime.UtcNow.AddDays(-7)).OrderByDescending(x => x.EndsAt).ToListAsync();
    var ids = cs.Select(x => x.Id).ToList();
    var parts = await db.Participants.Where(x => ids.Contains(x.ChallengeId)).ToListAsync();
    return Results.Ok(cs.Select(c =>
    {
        var joined = parts.Any(x => x.ChallengeId == c.Id && x.UserId == id);
        return new
        {
            c.Id, c.Name, c.Type, c.TargetMinutes, c.DurationDays, c.StartsAt, c.EndsAt, joined,
            code = joined ? c.Code : null, participants = parts.Count(x => x.ChallengeId == c.Id), ended = c.EndsAt < DateTime.UtcNow
        };
    }));
});
async Task<IResult> JoinChallenge(Db db, Guid uid, Challenge? c)
{
    if (c == null) return Results.NotFound(new { error = "Challenge not found" });
    if (c.EndsAt < DateTime.UtcNow) return Results.BadRequest(new { error = "Registration closed" });   // RG06
    if (!await db.Participants.AnyAsync(x => x.ChallengeId == c.Id && x.UserId == uid))
    {
        db.Participants.Add(new Participant { ChallengeId = c.Id, UserId = uid });
        await db.SaveChangesAsync();
    }
    return Results.Ok(new { c.Id, c.Name });
}
auth.MapPost("/challenges/{id:guid}/join", async (Db db, ClaimsPrincipal p, Guid id) =>
    await JoinChallenge(db, Uid(p), await db.Challenges.FindAsync(id)));
auth.MapPost("/challenges/join-code", async (Db db, ClaimsPrincipal p, CodeReq r) =>
{
    var code = (r.Code ?? "").Trim().ToUpperInvariant();
    return await JoinChallenge(db, Uid(p), await db.Challenges.FirstOrDefaultAsync(x => x.Code == code));
});
auth.MapGet("/challenges/{id:guid}/ranking", async (Db db, ClaimsPrincipal p, Guid id) =>
{
    var me = Uid(p);
    var c = await db.Challenges.FindAsync(id);
    if (c == null) return Results.NotFound();
    var uids = await db.Participants.Where(x => x.ChallengeId == id).Select(x => x.UserId).ToListAsync();
    var ss = await db.Sessions.Where(x => x.Counted && uids.Contains(x.UserId) && x.StartedAt >= c.StartsAt && x.StartedAt <= c.EndsAt).ToListAsync();
    var users = await db.Users.Where(x => uids.Contains(x.Id)).ToListAsync();
    var streak = c.Type == "streak";
    var rows = users.Select(usr =>
    {
        var mine = ss.Where(x => x.UserId == usr.Id).ToList();
        var minutes = mine.Sum(x => x.DurationSec) / 60;
        var qdays = mine.GroupBy(x => x.StartedAt.Date).Count(g => g.Sum(x => x.DurationSec) >= c.TargetMinutes * 60);
        var value = streak ? qdays : minutes;
        var reached = streak ? qdays >= c.DurationDays : minutes >= c.TargetMinutes;
        return new { usr.Username, value, reached, isMe = usr.Id == me };
    }).OrderByDescending(x => x.value).Select((x, i) => new { rank = i + 1, x.Username, x.value, x.reached, x.isMe });
    return Results.Ok(new { c.Name, c.Type, c.TargetMinutes, c.DurationDays, unit = streak ? "days" : "min", rows });
});

app.Run();

// ====================================================== MODELS
static class Cfg
{
    public const int MinValidSec = 30;     // minimum duration for a session to be counted
    public const int StreakSec = 300;      // daily minimum (5 min) to keep a streak
    public static readonly Dictionary<string, string> Badges = new()
    {
        ["first_step"] = "First Step", ["focus_master"] = "Focus Master (10h)", ["night_owl"] = "Night Owl",
        ["consistency"] = "Consistency (7 days)", ["study_champion"] = "Study Champion (100h)"
    };
}
class LiveHub : Hub { }
record RegisterReq(string? Username, string? Email, string? Password, string? FirstName, string? LastName, string? Country);
record LoginReq(string? Login, string? Password);
record ProfileReq(string? FirstName, string? LastName, string? Country, bool? IsPublic);
record StartReq(string? Subject, string? Mode, int TargetSec);
record StopReq(int? Tz);
record ChallengeReq(string? Name, string? Type, int TargetMinutes, int Days);
record CodeReq(string? Code);
class User
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Username { get; set; } = ""; public string Email { get; set; } = ""; public string PasswordHash { get; set; } = "";
    public string FirstName { get; set; } = ""; public string LastName { get; set; } = ""; public string Country { get; set; } = "";
    public bool IsPublic { get; set; } = true; public int Xp { get; set; }
    public DateTime CreatedAt { get; set; } = DateTime.UtcNow;
}
class Session
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid UserId { get; set; }
    public string Subject { get; set; } = "General"; public string Mode { get; set; } = "focus";
    public int TargetSec { get; set; }
    public DateTime StartedAt { get; set; }
    public DateTime? PausedAt { get; set; }
    public DateTime? EndedAt { get; set; }
    public double PausedSec { get; set; }
    public string Status { get; set; } = "running";   // running | paused | done
    public int DurationSec { get; set; }
    public bool Counted { get; set; }
    public double Elapsed(DateTime now)
    {
        var end = Status == "running" ? now : Status == "paused" ? (PausedAt ?? now) : (EndedAt ?? now);
        return Math.Max(0, (end - StartedAt).TotalSeconds - PausedSec);
    }
}
class Challenge
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Name { get; set; } = ""; public string Type { get; set; } = "timegoal"; public string Code { get; set; } = "";
    public Guid CreatorId { get; set; }
    public int TargetMinutes { get; set; } public int DurationDays { get; set; }
    public DateTime StartsAt { get; set; } public DateTime EndsAt { get; set; }
}
class Participant { public Guid ChallengeId { get; set; } public Guid UserId { get; set; } }
class Achievement
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid UserId { get; set; } public string Code { get; set; } = "";
    public DateTime At { get; set; } = DateTime.UtcNow;
}
class Db(DbContextOptions<Db> o) : DbContext(o)
{
    public DbSet<User> Users => Set<User>();
    public DbSet<Session> Sessions => Set<Session>();
    public DbSet<Challenge> Challenges => Set<Challenge>();
    public DbSet<Participant> Participants => Set<Participant>();
    public DbSet<Achievement> Achievements => Set<Achievement>();
    protected override void OnModelCreating(ModelBuilder m)
    {
        m.Entity<Participant>().HasKey(x => new { x.ChallengeId, x.UserId });
        m.Entity<User>().HasIndex(x => x.Email).IsUnique();
        m.Entity<User>().HasIndex(x => x.Username).IsUnique();
        m.Entity<Session>().HasIndex(x => new { x.UserId, x.StartedAt });
    }
}
