using System.Text;
using System.Text.Json;
using Microsoft.Extensions.Caching.Memory;

namespace XRCouch.Server;

/// <summary>The latest live room for one sharing device, as viewers get it.</summary>
public sealed record SyncSnapshot(long Version, bool Active, string Name, DateTime UpdatedAt, string? RoomJson)
{
    /// <summary>The poll response, written straight from the stored room text without re-parsing it.</summary>
    public string ToResponseJson()
    {
        using var stream = new MemoryStream();
        using (var w = new Utf8JsonWriter(stream))
        {
            w.WriteStartObject();
            w.WriteNumber("version", Version);
            w.WriteBoolean("active", Active);
            w.WriteString("name", Name);
            w.WriteString("updatedAt", DateTime.SpecifyKind(UpdatedAt, DateTimeKind.Utc));
            w.WritePropertyName("room");
            if (Active && RoomJson is not null)
                w.WriteRawValue(RoomJson, skipInputValidation: true);  // Checked when it was uploaded.
            else
                w.WriteNullValue();
            w.WriteEndObject();
        }
        return Encoding.UTF8.GetString(stream.ToArray());
    }
}

/// <summary>
/// Keeps each sharing device's latest live room in memory, so viewers' polls don't go
/// to the database. One entry per share code, replaced on every upload and removed when
/// the host stops sharing. An entry is dropped after SyncCache:IdleMinutes without an
/// upload or poll, and the whole cache is capped at SyncCache:MaxMegabytes. Anything not
/// in the cache is read from the database as before.
///
/// This assumes one server process. On a web farm, or an IIS app pool with more than one
/// worker process, set SyncCache:Enabled to false.
/// </summary>
public sealed class SyncCache(IConfiguration config)
{
    readonly bool _enabled = config.GetValue("SyncCache:Enabled", true);
    readonly TimeSpan _idle = TimeSpan.FromMinutes(config.GetValue("SyncCache:IdleMinutes", 10));
    readonly MemoryCache _cache = new(new MemoryCacheOptions
    {
        SizeLimit = config.GetValue("SyncCache:MaxMegabytes", 50L) * 1024 * 1024,
    });

    public bool TryGet(string shareCode, out SyncSnapshot? snapshot)
    {
        snapshot = null;
        return _enabled && _cache.TryGetValue(shareCode, out snapshot);
    }

    public void Set(string shareCode, SyncSnapshot snapshot)
    {
        if (!_enabled)
            return;
        // Size in bytes, roughly: .NET strings are two bytes a character.
        var size = 256L + 2L * ((snapshot.RoomJson?.Length ?? 0) + snapshot.Name.Length);
        _cache.Set(shareCode, snapshot, new MemoryCacheEntryOptions { Size = size, SlidingExpiration = _idle });
    }

    public void Remove(string shareCode) => _cache.Remove(shareCode);
}
