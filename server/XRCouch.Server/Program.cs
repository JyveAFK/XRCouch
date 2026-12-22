using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using System.Threading.RateLimiting;
using Microsoft.AspNetCore.RateLimiting;
using Microsoft.EntityFrameworkCore;
using XRCouch.Server;
using XRCouch.Server.Data;

// XR Couch room server: stores each device's saved rooms, and relays live sync sessions.
//
// Writing needs the device's secret key in the X-Device-Key header. Reading another
// device's rooms or its live session needs only its 5-character share code.
//
// The web page in wwwroot/ shows a share code's rooms and downloads them for Blender.

// The web page's files sit next to the program, which isn't always the folder it's started from.
var pageFolder = Path.Combine(AppContext.BaseDirectory, "wwwroot");
var builder = WebApplication.CreateBuilder(new WebApplicationOptions
{
    Args = args,
    WebRootPath = Directory.Exists(pageFolder) ? pageFolder : null,
});

var connectionString = builder.Configuration.GetConnectionString("XRCouch");
if (string.IsNullOrWhiteSpace(connectionString))
    throw new InvalidOperationException("Set ConnectionStrings:XRCouch in appsettings.json or the ConnectionStrings__XRCouch environment variable.");
var provider = builder.Configuration["Database:Provider"] ?? "SqlServer";

builder.Services.AddDbContext<RoomDb>(options =>
{
    if (provider.Equals("Sqlite", StringComparison.OrdinalIgnoreCase))
        options.UseSqlite(connectionString);  // Handy for trying the server out locally.
    else
        options.UseSqlServer(connectionString);
});

builder.Services.AddSingleton<SyncCache>();

// For the web page's material textures. Redirects are off so they can't lead to another server.
const int MaxMaterialBytes = 20 * 1024 * 1024;
builder.Services.AddHttpClient("materials", c =>
{
    c.Timeout = TimeSpan.FromSeconds(20);
    c.MaxResponseContentBufferSize = MaxMaterialBytes;
}).ConfigurePrimaryHttpMessageHandler(() => new SocketsHttpHandler { AllowAutoRedirect = false });
// The default covers servers set up before this setting existed.
var materialServers = (builder.Configuration.GetSection("Materials:Servers").Get<string[]>() ?? ["https://keybiscuit.com/mats/"])
    .Where(s => !string.IsNullOrWhiteSpace(s))
    .Select(s => new Uri(s.Trim().TrimEnd('/') + "/").AbsoluteUri)
    .ToArray();

const int MaxBodyBytes = 2 * 1024 * 1024;
builder.WebHost.ConfigureKestrel(k => k.Limits.MaxRequestBodySize = MaxBodyBytes);

// A viewer polls about once a second and a host uploads up to twice a second,
// so this is generous for real use and still stops runaway clients.
var perMinute = builder.Configuration.GetValue("RateLimit:RequestsPerMinute", 600);
builder.Services.AddRateLimiter(o =>
{
    o.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
    o.GlobalLimiter = PartitionedRateLimiter.Create<HttpContext, string>(ctx =>
        RateLimitPartition.GetFixedWindowLimiter(
            ctx.Connection.RemoteIpAddress?.ToString() ?? "unknown",
            _ => new FixedWindowRateLimiterOptions { PermitLimit = perMinute, Window = TimeSpan.FromMinutes(1) }));
});

var app = builder.Build();

// "dotnet XRCouch.Server.dll --print-schema" prints the CREATE TABLE script EF Core expects.
if (args.Contains("--print-schema"))
{
    using var scope = app.Services.CreateScope();
    Console.WriteLine(scope.ServiceProvider.GetRequiredService<RoomDb>().Database.GenerateCreateScript());
    return;
}

if (builder.Configuration.GetValue("Database:CreateTables", false))
{
    using var scope = app.Services.CreateScope();
    scope.ServiceProvider.GetRequiredService<RoomDb>().Database.EnsureCreated();
}

// Any unexpected error is logged in full (see the stdout log on IIS) and answered as
// JSON, so the app shows something more useful than a bare 500.
app.UseExceptionHandler(errorApp => errorApp.Run(async ctx =>
{
    var ex = ctx.Features.Get<Microsoft.AspNetCore.Diagnostics.IExceptionHandlerFeature>()?.Error;
    var detailed = app.Configuration.GetValue("Diagnostics:DetailedErrors", false);
    ctx.Response.StatusCode = StatusCodes.Status500InternalServerError;
    await ctx.Response.WriteAsJsonAsync(new
    {
        error = detailed && ex is not null
            ? $"Server error: {Innermost(ex).Message}"
            : "Server error. Open /api/health/db on the server, or check its log.",
    });
}));

app.UseDefaultFiles();
app.UseStaticFiles();
app.UseRateLimiter();

var api = app.MapGroup("/api");

api.MapGet("/health", () => Results.Ok(new { ok = true, app = "XR Couch room server" }));

// Checks the database: connection string, login, and that the three tables exist.
api.MapGet("/health/db", async (RoomDb db) =>
{
    var tables = new Dictionary<string, string>();
    async Task Check(string name, Func<Task> query)
    {
        try
        {
            await query();
            tables[name] = "ok";
        }
        catch (Exception ex)
        {
            tables[name] = $"{ex.GetType().Name}: {Innermost(ex).Message}";
        }
    }
    try
    {
        if (!await db.Database.CanConnectAsync())
            await db.Database.OpenConnectionAsync();  // Throws with the real reason.
    }
    catch (Exception ex)
    {
        return Results.Json(new { ok = false, provider, connect = $"{ex.GetType().Name}: {Innermost(ex).Message}" }, statusCode: 500);
    }
    await Check("devices", () => db.Devices.AnyAsync());
    await Check("rooms", () => db.Rooms.AnyAsync());
    await Check("sync_sessions", () => db.SyncSessions.AnyAsync());
    var ok = tables.Values.All(v => v == "ok");
    return Results.Json(new { ok, provider, connect = "ok", tables }, statusCode: ok ? 200 : 500);
});

// ---------------------------------------------------------------- devices

// The app calls this once with its secret key and the share code it made up. The
// server keeps that code unless another device already has it, and returns the code
// to use. Calling again with the same key returns the same code.
api.MapPost("/devices/register", async (HttpContext ctx, RegisterRequest? body, RoomDb db) =>
{
    var key = DeviceKey(ctx);
    if (key is null)
        return Error(400, "Send a device key of 32 to 128 characters in the X-Device-Key header.");
    var hash = ShareCodes.HashKey(key);
    var now = DateTime.UtcNow;

    var device = await db.Devices.FirstOrDefaultAsync(d => d.KeyHash == hash);
    if (device is not null)
    {
        device.LastSeenAt = now;
        await db.SaveChangesAsync();
        return Results.Ok(new { shareCode = device.ShareCode });
    }

    var code = ShareCodes.Normalize(body?.ShareCode);
    for (var attempt = 0; attempt < 20; attempt++)
    {
        if (code is not null && !await db.Devices.AnyAsync(d => d.ShareCode == code))
        {
            db.Devices.Add(new Device { ShareCode = code, KeyHash = hash, CreatedAt = now, LastSeenAt = now });
            try
            {
                await db.SaveChangesAsync();
                return Results.Ok(new { shareCode = code });
            }
            catch (DbUpdateException)
            {
                db.ChangeTracker.Clear();  // Someone took the code at the same moment; try another.
                if (await db.Devices.AnyAsync(d => d.KeyHash == hash))
                    return Results.Ok(new { shareCode = (await db.Devices.FirstAsync(d => d.KeyHash == hash)).ShareCode });
            }
        }
        code = ShareCodes.NewCode();
    }
    return Error(503, "Couldn't find a free share code. Try again.");
});

// ---------------------------------------------------------------- your own rooms

api.MapGet("/rooms", async (HttpContext ctx, RoomDb db) =>
{
    var device = await Authenticate(ctx, db);
    if (device is null)
        return Unauthorized();
    return Results.Ok(new { rooms = await ListRooms(db, device.Id) });
});

api.MapGet("/rooms/{roomKey}", async (HttpContext ctx, string roomKey, RoomDb db) =>
{
    var device = await Authenticate(ctx, db);
    if (device is null)
        return Unauthorized();
    return await RoomData(db, device.Id, roomKey);
});

api.MapPut("/rooms/{roomKey}", async (HttpContext ctx, string roomKey, RoomDb db) =>
{
    var device = await Authenticate(ctx, db);
    if (device is null)
        return Unauthorized();
    if (!RoomKeyPattern().IsMatch(roomKey))
        return Error(400, "Room ids are 1 to 64 lower-case letters, digits or _.");
    var parsed = await ReadRoomJson(ctx);
    if (parsed.Error is not null)
        return Error(400, parsed.Error);

    var now = DateTime.UtcNow;
    var room = await db.Rooms.FirstOrDefaultAsync(r => r.DeviceId == device.Id && r.RoomKey == roomKey);
    var created = room is null;
    room ??= db.Rooms.Add(new Room { DeviceId = device.Id, RoomKey = roomKey }).Entity;
    room.Name = parsed.Name;
    room.PieceCount = parsed.Pieces;
    room.LightCount = parsed.Lights;
    room.Data = parsed.Json;
    room.UpdatedAt = now;
    device.LastSeenAt = now;
    await db.SaveChangesAsync();
    return Results.Ok(new { id = roomKey, created, updatedAt = now });
});

api.MapDelete("/rooms/{roomKey}", async (HttpContext ctx, string roomKey, RoomDb db) =>
{
    var device = await Authenticate(ctx, db);
    if (device is null)
        return Unauthorized();
    var deleted = await db.Rooms.Where(r => r.DeviceId == device.Id && r.RoomKey == roomKey).ExecuteDeleteAsync();
    return deleted > 0 ? Results.NoContent() : Error(404, "No room with that id.");
});

// ---------------------------------------------------------------- someone else's rooms, read-only

api.MapGet("/shared/{code}/rooms", async (string code, RoomDb db) =>
{
    var device = await ByCode(db, code);
    if (device is null)
        return Error(404, "No device has that share code.");
    return Results.Ok(new { rooms = await ListRooms(db, device.Id) });
});

api.MapGet("/shared/{code}/rooms/{roomKey}", async (string code, string roomKey, RoomDb db) =>
{
    var device = await ByCode(db, code);
    if (device is null)
        return Error(404, "No device has that share code.");
    return await RoomData(db, device.Id, roomKey);
});

// ---------------------------------------------------------------- materials for the web page

// Browsers can't read another site's files unless it allows it, so the page asks for
// materials here. Only files under the addresses in Materials:Servers are fetched.
api.MapGet("/material-file", async (string url, IHttpClientFactory clients, HttpContext ctx) =>
{
    if (!Uri.TryCreate(url, UriKind.Absolute, out var uri)
        || EscapedPathPattern().IsMatch(uri.AbsoluteUri)
        || !materialServers.Any(s => uri.AbsoluteUri.StartsWith(s, StringComparison.Ordinal)))
        return Error(403, "Its material server isn't in the room server's Materials:Servers setting.");
    var type = Path.GetExtension(uri.AbsolutePath).ToLowerInvariant() switch
    {
        ".tres" => "text/plain; charset=utf-8",
        ".png" => "image/png",
        ".jpg" or ".jpeg" => "image/jpeg",
        ".webp" => "image/webp",
        _ => null,
    };
    if (type is null)
        return Error(400, "Only .tres, PNG, JPG and WebP files can be fetched.");
    try
    {
        using var res = await clients.CreateClient("materials").GetAsync(uri, ctx.RequestAborted);
        if (!res.IsSuccessStatusCode)
            return Error(502, $"The material server said {(int)res.StatusCode}.");
        var bytes = await res.Content.ReadAsByteArrayAsync(ctx.RequestAborted);
        ctx.Response.Headers.CacheControl = "public, max-age=3600";
        ctx.Response.Headers.XContentTypeOptions = "nosniff";
        return Results.Bytes(bytes, type);
    }
    catch (Exception ex) when (ex is HttpRequestException || (ex is TaskCanceledException && !ctx.RequestAborted.IsCancellationRequested))
    {
        return Error(502, "The material server didn't answer.");
    }
});

// ---------------------------------------------------------------- live sync

// The host uploads the whole room whenever it changes. Each upload gets the next version.
api.MapPut("/sync", async (HttpContext ctx, RoomDb db, SyncCache cache) =>
{
    var device = await Authenticate(ctx, db);
    if (device is null)
        return Unauthorized();
    var parsed = await ReadRoomJson(ctx);
    if (parsed.Error is not null)
        return Error(400, parsed.Error);

    var now = DateTime.UtcNow;
    var session = await db.SyncSessions.FindAsync(device.Id);
    session ??= db.SyncSessions.Add(new SyncSession { DeviceId = device.Id }).Entity;
    session.Version += 1;
    session.Active = true;
    session.RoomName = parsed.Name;
    session.Data = parsed.Json;
    session.UpdatedAt = now;
    device.LastSeenAt = now;
    await db.SaveChangesAsync();
    cache.Set(device.ShareCode, new SyncSnapshot(session.Version, true, session.RoomName, now, session.Data));
    return Results.Ok(new { version = session.Version });
});

// The host stops sharing. Viewers see the next version with active = false.
api.MapDelete("/sync", async (HttpContext ctx, RoomDb db, SyncCache cache) =>
{
    var device = await Authenticate(ctx, db);
    if (device is null)
        return Unauthorized();
    var session = await db.SyncSessions.FindAsync(device.Id);
    if (session is not null && session.Active)
    {
        session.Active = false;
        session.Version += 1;
        session.UpdatedAt = DateTime.UtcNow;
        await db.SaveChangesAsync();
    }
    cache.Remove(device.ShareCode);
    return Results.NoContent();
});

// Viewers poll this with the last version they have. 204 means nothing new.
// Answered from memory when the session is cached; see SyncCache.
api.MapGet("/sync/{code}", async (string code, long? after, RoomDb db, SyncCache cache) =>
{
    var normal = ShareCodes.Normalize(code);
    if (normal is null)
        return Error(404, "No device has that share code.");
    if (!cache.TryGet(normal, out var snap) || snap is null)
    {
        var device = await ByCode(db, normal);
        if (device is null)
            return Error(404, "No device has that share code.");
        var session = await db.SyncSessions.AsNoTracking().FirstOrDefaultAsync(s => s.DeviceId == device.Id);
        if (session is null)
            return Error(404, "That device hasn't started sharing live yet.");
        snap = new SyncSnapshot(session.Version, session.Active, session.RoomName, session.UpdatedAt,
            session.Active ? session.Data : null);
        cache.Set(normal, snap);
    }
    if (after is not null && snap.Version <= after)
        return Results.NoContent();
    return Results.Text(snap.ToResponseJson(), "application/json");
});

app.Run();

// ---------------------------------------------------------------- helpers

static string? DeviceKey(HttpContext ctx)
{
    var key = ctx.Request.Headers["X-Device-Key"].ToString().Trim();
    return key.Length is >= 32 and <= 128 ? key : null;
}

static async Task<Device?> Authenticate(HttpContext ctx, RoomDb db)
{
    var key = DeviceKey(ctx);
    if (key is null)
        return null;
    var hash = ShareCodes.HashKey(key);
    return await db.Devices.FirstOrDefaultAsync(d => d.KeyHash == hash);
}

static async Task<Device?> ByCode(RoomDb db, string code)
{
    var normal = ShareCodes.Normalize(code);
    return normal is null ? null : await db.Devices.AsNoTracking().FirstOrDefaultAsync(d => d.ShareCode == normal);
}

static async Task<List<RoomSummary>> ListRooms(RoomDb db, long deviceId) =>
    await db.Rooms.AsNoTracking()
        .Where(r => r.DeviceId == deviceId)
        .OrderByDescending(r => r.UpdatedAt)
        .Select(r => new RoomSummary(r.RoomKey, r.Name, r.PieceCount, r.LightCount, r.UpdatedAt))
        .ToListAsync();

static async Task<IResult> RoomData(RoomDb db, long deviceId, string roomKey)
{
    var data = await db.Rooms.AsNoTracking()
        .Where(r => r.DeviceId == deviceId && r.RoomKey == roomKey)
        .Select(r => r.Data)
        .FirstOrDefaultAsync();
    return data is null ? Error(404, "No room with that id.") : Results.Text(data, "application/json");
}

// Checks the body is a room the app wrote, and pulls out the name and counts for listing.
static async Task<ParsedRoom> ReadRoomJson(HttpContext ctx)
{
    string text;
    using (var reader = new StreamReader(ctx.Request.Body))
        text = await reader.ReadToEndAsync();
    JsonObject? obj;
    try
    {
        obj = JsonNode.Parse(text) as JsonObject;
    }
    catch (JsonException)
    {
        obj = null;
    }
    if (obj is null || obj["pieces"] is not JsonArray pieces)
        return new ParsedRoom(Error: "The body must be a room: a JSON object with a \"pieces\" list.");
    var name = (obj["name"]?.GetValueKind() == JsonValueKind.String ? obj["name"]!.GetValue<string>() : "").Trim();
    if (name.Length > 80)
        name = name[..80];
    var lights = obj["lights"] as JsonArray;
    return new ParsedRoom(text, name, pieces.Count, lights?.Count ?? 0, null);
}

static Exception Innermost(Exception ex)
{
    while (ex.InnerException is not null)
        ex = ex.InnerException;
    return ex;
}

static IResult Error(int status, string message) => Results.Json(new { error = message }, statusCode: status);

static IResult Unauthorized() => Error(401, "Unknown or missing device key. Register the device first.");

record RegisterRequest(string? ShareCode);

record RoomSummary(string Id, string Name, int Pieces, int Lights, DateTime UpdatedAt);

record ParsedRoom(string Json = "", string Name = "", int Pieces = 0, int Lights = 0, string? Error = null);

partial class Program
{
    [GeneratedRegex("^[a-z0-9_]{1,64}$")]
    private static partial Regex RoomKeyPattern();

    // Escaped dots and slashes, which could climb out of an allowed folder.
    [GeneratedRegex("%2e|%2f|%5c", RegexOptions.IgnoreCase)]
    private static partial Regex EscapedPathPattern();
}
