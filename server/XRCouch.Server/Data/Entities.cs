namespace XRCouch.Server.Data;

/// <summary>One headset or phone. The share code is public and read-only; the key is secret.</summary>
public class Device
{
    public long Id { get; set; }

    /// <summary>5 characters from <see cref="ShareCodes.Alphabet"/>, shown in Share options.</summary>
    public string ShareCode { get; set; } = "";

    /// <summary>SHA-256 of the device's secret key, as 64 lower-case hex characters.</summary>
    public string KeyHash { get; set; } = "";

    public DateTime CreatedAt { get; set; }
    public DateTime LastSeenAt { get; set; }
}

/// <summary>A saved room, stored as the same JSON the app writes to its own rooms folder.</summary>
public class Room
{
    public long Id { get; set; }
    public long DeviceId { get; set; }

    /// <summary>The app's room id, made from the name: lower case letters, digits and _.</summary>
    public string RoomKey { get; set; } = "";

    public string Name { get; set; } = "";
    public int PieceCount { get; set; }
    public int LightCount { get; set; }
    public string Data { get; set; } = "";
    public DateTime UpdatedAt { get; set; }
}

/// <summary>A device's live sync session. There is at most one per device.</summary>
public class SyncSession
{
    public long DeviceId { get; set; }

    /// <summary>Goes up by one on every upload, and when the session stops.</summary>
    public long Version { get; set; }

    public bool Active { get; set; }
    public string RoomName { get; set; } = "";
    public string Data { get; set; } = "";
    public DateTime UpdatedAt { get; set; }
}
