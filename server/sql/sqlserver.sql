-- XR Couch room server: tables for SQL Server 2016 or later (also Azure SQL).
--
-- 1. Create an empty database, for example:  CREATE DATABASE XRCouch;
-- 2. Run this script in that database (SSMS, Azure Data Studio, or sqlcmd -d XRCouch -i sqlserver.sql).
-- 3. Give the app a login that can read and write these tables (see the end of this file).
--
-- The app's own command "dotnet XRCouch.Server.dll --print-schema" prints the same tables.
-- Running this script twice is safe: it skips tables that already exist.

-- One row per headset or phone. share_code is public and gives read-only access;
-- key_hash is the SHA-256 of the device's secret key, which is needed to write.
IF OBJECT_ID(N'dbo.devices', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.devices (
        id            bigint       IDENTITY(1,1) NOT NULL,
        share_code    varchar(5)   NOT NULL,
        key_hash      varchar(64)  NOT NULL,
        created_at    datetime2    NOT NULL,
        last_seen_at  datetime2    NOT NULL,
        CONSTRAINT PK_devices PRIMARY KEY (id)
    );
    CREATE UNIQUE INDEX ux_devices_share_code ON dbo.devices (share_code);
    CREATE UNIQUE INDEX ux_devices_key_hash ON dbo.devices (key_hash);
END
GO

-- Saved rooms. data holds the room exactly as the app saves it (JSON);
-- name and the counts are copied out of it for the room list.
IF OBJECT_ID(N'dbo.rooms', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.rooms (
        id           bigint         IDENTITY(1,1) NOT NULL,
        device_id    bigint         NOT NULL,
        room_key     varchar(64)    NOT NULL,   -- the app's id for the room, made from its name
        name         nvarchar(80)   NOT NULL,
        piece_count  int            NOT NULL,
        light_count  int            NOT NULL,
        data         nvarchar(max)  NOT NULL,
        updated_at   datetime2      NOT NULL,   -- UTC
        CONSTRAINT PK_rooms PRIMARY KEY (id),
        CONSTRAINT FK_rooms_devices_device_id FOREIGN KEY (device_id)
            REFERENCES dbo.devices (id) ON DELETE CASCADE
    );
    CREATE UNIQUE INDEX ux_rooms_device_room ON dbo.rooms (device_id, room_key);
END
GO

-- Live sync: at most one session per device. version goes up by one on every
-- upload (and when the host stops), so viewers can ask for "newer than N".
IF OBJECT_ID(N'dbo.sync_sessions', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.sync_sessions (
        device_id   bigint         NOT NULL,
        version     bigint         NOT NULL,
        active      bit            NOT NULL,
        room_name   nvarchar(80)   NOT NULL,
        data        nvarchar(max)  NOT NULL,
        updated_at  datetime2      NOT NULL,   -- UTC
        CONSTRAINT PK_sync_sessions PRIMARY KEY (device_id),
        CONSTRAINT FK_sync_sessions_devices_device_id FOREIGN KEY (device_id)
            REFERENCES dbo.devices (id) ON DELETE CASCADE
    );
END
GO

-- A login for the app with read/write rights on this database only.
-- Pick your own password, then put the same values in the connection string.
--
-- USE master;
-- CREATE LOGIN xrcouch WITH PASSWORD = 'CHANGE_ME_to_a_long_password';
-- USE XRCouch;
-- CREATE USER xrcouch FOR LOGIN xrcouch;
-- ALTER ROLE db_datareader ADD MEMBER xrcouch;
-- ALTER ROLE db_datawriter ADD MEMBER xrcouch;
