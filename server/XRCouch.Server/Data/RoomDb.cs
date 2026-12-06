using Microsoft.EntityFrameworkCore;

namespace XRCouch.Server.Data;

/// <summary>
/// Table and column names are spelled out so they match the scripts in server/sql,
/// whichever database engine is used.
/// </summary>
public class RoomDb(DbContextOptions<RoomDb> options) : DbContext(options)
{
    public DbSet<Device> Devices => Set<Device>();
    public DbSet<Room> Rooms => Set<Room>();
    public DbSet<SyncSession> SyncSessions => Set<SyncSession>();

    protected override void OnModelCreating(ModelBuilder b)
    {
        b.Entity<Device>(e =>
        {
            e.ToTable("devices");
            e.HasKey(x => x.Id);
            e.Property(x => x.Id).HasColumnName("id").ValueGeneratedOnAdd();
            e.Property(x => x.ShareCode).HasColumnName("share_code").HasMaxLength(5).IsUnicode(false).IsRequired();
            e.Property(x => x.KeyHash).HasColumnName("key_hash").HasMaxLength(64).IsUnicode(false).IsRequired();
            e.Property(x => x.CreatedAt).HasColumnName("created_at");
            e.Property(x => x.LastSeenAt).HasColumnName("last_seen_at");
            e.HasIndex(x => x.ShareCode).IsUnique().HasDatabaseName("ux_devices_share_code");
            e.HasIndex(x => x.KeyHash).IsUnique().HasDatabaseName("ux_devices_key_hash");
        });

        b.Entity<Room>(e =>
        {
            e.ToTable("rooms");
            e.HasKey(x => x.Id);
            e.Property(x => x.Id).HasColumnName("id").ValueGeneratedOnAdd();
            e.Property(x => x.DeviceId).HasColumnName("device_id");
            e.Property(x => x.RoomKey).HasColumnName("room_key").HasMaxLength(64).IsUnicode(false).IsRequired();
            e.Property(x => x.Name).HasColumnName("name").HasMaxLength(80).IsRequired();
            e.Property(x => x.PieceCount).HasColumnName("piece_count");
            e.Property(x => x.LightCount).HasColumnName("light_count");
            e.Property(x => x.Data).HasColumnName("data").IsRequired();
            e.Property(x => x.UpdatedAt).HasColumnName("updated_at");
            e.HasIndex(x => new { x.DeviceId, x.RoomKey }).IsUnique().HasDatabaseName("ux_rooms_device_room");
            e.HasOne<Device>().WithMany().HasForeignKey(x => x.DeviceId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<SyncSession>(e =>
        {
            e.ToTable("sync_sessions");
            e.HasKey(x => x.DeviceId);
            e.Property(x => x.DeviceId).HasColumnName("device_id").ValueGeneratedNever();
            e.Property(x => x.Version).HasColumnName("version");
            e.Property(x => x.Active).HasColumnName("active");
            e.Property(x => x.RoomName).HasColumnName("room_name").HasMaxLength(80).IsRequired();
            e.Property(x => x.Data).HasColumnName("data").IsRequired();
            e.Property(x => x.UpdatedAt).HasColumnName("updated_at");
            e.HasOne<Device>().WithOne().HasForeignKey<SyncSession>(x => x.DeviceId).OnDelete(DeleteBehavior.Cascade);
        });
    }
}
