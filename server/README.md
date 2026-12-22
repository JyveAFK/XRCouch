# XR Couch room server

A small ASP.NET Core (.NET 9) web API that stores each headset's or phone's saved
rooms in SQL Server and relays live sync sessions. The app talks to it over plain
REST: uploads, lists, downloads, and polling about once a second while watching.
It also serves a web page, at its own address, that shows a share code's rooms in 3D and
downloads them as `.glb` files for Blender.

## Set up the database

1. Create an empty database, for example `CREATE DATABASE XRCouch;`.
2. Run [`sql/sqlserver.sql`](sql/sqlserver.sql) in it. It makes three tables:
   - `devices`: one row per headset or phone, with its public 5-character share code
     and the SHA-256 hash of its secret key.
   - `rooms`: saved rooms, as the same JSON the app writes on the device.
   - `sync_sessions`: the latest live room for each device that shares live, with a
     version number that goes up on every upload.
3. Create a login for the app with `db_datareader` and `db_datawriter` (commented at
   the end of the script).

## Configure

Settings are in `XRCouch.Server/appsettings.json`. Any of them can be set with an
environment variable instead, using `__` for each level, which keeps the password
out of the file:

| Setting | Environment variable | What it is |
| --- | --- | --- |
| `ConnectionStrings:XRCouch` | `ConnectionStrings__XRCouch` | SQL Server connection string, e.g. `Server=myserver;Database=XRCouch;User Id=xrcouch;Password=...;TrustServerCertificate=True;` |
| `Urls` | `Urls` | Where it listens. Default `http://0.0.0.0:5080`. |
| `RateLimit:RequestsPerMinute` | `RateLimit__RequestsPerMinute` | Per IP address. Default 600. |
| `SyncCache:Enabled` | `SyncCache__Enabled` | Default `true`: viewers' live polls are answered from memory instead of SQL Server. Set `false` on a web farm or an app pool with more than one worker process. |
| `SyncCache:IdleMinutes` | `SyncCache__IdleMinutes` | A sharing device's entry is dropped after this long with no upload or poll. Default 10. |
| `SyncCache:MaxMegabytes` | `SyncCache__MaxMegabytes` | Upper limit for the whole cache. Default 50. |
| `Materials:Servers` | `Materials__Servers__0`, `__1`... | Material servers the web page may fetch materials from. Default `https://keybiscuit.com/mats/`. Pieces with materials from anywhere else are a plain colour there. |
| `Database:Provider` | `Database__Provider` | `SqlServer` (default) or `Sqlite`. |
| `Diagnostics:DetailedErrors` | `Diagnostics__DetailedErrors` | `true` sends the real error message to the app. Default `false`. |
| `Database:CreateTables` | `Database__CreateTables` | `true` makes the tables on start if they're missing, instead of running the script. |

To try it on your own computer without SQL Server, use SQLite:

```
cd server/XRCouch.Server
ConnectionStrings__XRCouch="Data Source=xrcouch.db" Database__Provider=Sqlite Database__CreateTables=true dotnet run
```

## Run it

Build once with `dotnet publish server/XRCouch.Server -c Release -o publish`, or download
the `XRCouch-room-server` artifact from a **Build Room Server** run in GitHub Actions.

It runs on any .NET 9 runtime from 9.0.0 up (9.0.4 is fine), and needs both
`Microsoft.NETCore.App` and `Microsoft.AspNetCore.App` 9.x. Check with
`dotnet --list-runtimes`. If ASP.NET Core is missing, install the
[ASP.NET Core 9 Runtime or Hosting Bundle](https://dotnet.microsoft.com/download/dotnet/9.0).

Then run it one of these ways:

- **Windows / IIS**: install the [ASP.NET Core 9 Hosting Bundle](https://dotnet.microsoft.com/download/dotnet/9.0),
  make a site pointing at the `publish` folder, and set its application pool to
  "No Managed Code". Put the connection string in `appsettings.json` there, or as an
  environment variable in `web.config`.
- **Anywhere with .NET 9**: `dotnet publish/XRCouch.Server.dll`, kept running as a
  Windows service or systemd unit, optionally behind nginx or IIS for HTTPS.
- **Docker**: `docker build -t xrcouch-server server` and run it with
  `-p 5080:8080 -e ConnectionStrings__XRCouch="..."`.

Then in the app, open the gear menu → **Room server** and type the address, such as
`http://192.168.1.20:5080` or `https://rooms.example.com`. `GET /api/health` answers
`{"ok":true}` when it's up.

## The web page

Open the server's address in a browser. The page is in `XRCouch.Server/wwwroot/`, and
`dotnet publish` includes it. It has no build step: `lib/three/` is a plain copy of the
parts of [three.js](https://threejs.org) 0.188.0 it uses.

`shapes.json` holds the furniture's shapes and colours, written from the app's scripts.
After changing furniture, fabrics or colours in the app, write it again and republish:

```
godot --headless --path . --import
godot --headless --path . -s tools/export_shapes.gd
```

When updating a server that's already running, copy the whole `publish` folder, including
`wwwroot`, but keep your own `appsettings.json`. The database doesn't change.

## When something goes wrong

- `GET /api/health` only shows the app is running. `GET /api/health/db` also connects
  to the database and reads each table, and shows the exact error if one fails.
- Set `Diagnostics:DetailedErrors` to `true` (or the `Diagnostics__DetailedErrors`
  environment variable) and the app shows the server's error message instead of a
  plain "Server error". Turn it off again once things work.
- On IIS, turn on the log in the site's `web.config`: set `stdoutLogEnabled="true"`
  and `stdoutLogFile=".\logs\stdout"`, make a `logs` folder next to it, and give the
  app pool's user (`IIS AppPool\<pool name>`) write access to it.
- Using `Integrated Security=True` in the connection string? On IIS that logs in as
  `IIS AppPool\<pool name>`, which needs its own SQL Server login and database user.
  A SQL login (`User Id=...;Password=...`) avoids that.
- Hosting in a subfolder works: if the site is `https://server/mobilesync/`, use that
  as the Room server address in the app.

## API

Writing needs the device's secret key in an `X-Device-Key` header. Reading someone
else's rooms or live session needs only their share code.

| Call | Key? | What it does |
| --- | --- | --- |
| `GET /api/health` | no | Whether the app is running. Doesn't check the database. |
| `GET /api/health/db` | no | Database check: connection and each table. |
| `POST /api/devices/register` `{shareCode}` | yes | Registers the device. Keeps its code unless taken; returns `{shareCode}`. |
| `GET /api/rooms` | yes | Your rooms: `{rooms: [{id, name, pieces, lights, updatedAt}]}` |
| `GET` / `PUT` / `DELETE /api/rooms/{id}` | yes | Download, upload (body is the room JSON) or delete one of your rooms. |
| `GET /api/shared/{code}/rooms` | no | Another device's rooms, read-only. |
| `GET /api/shared/{code}/rooms/{id}` | no | Download one of them. |
| `GET /api/material-file?url=` | no | For the web page: one material file from a server in `Materials:Servers`. |
| `PUT /api/sync` | yes | Upload the live room; returns `{version}`. |
| `DELETE /api/sync` | yes | Stop sharing live. |
| `GET /api/sync/{code}?after=N` | no | `204` if nothing is newer than version N, otherwise `{version, active, name, room}`. |

`dotnet XRCouch.Server.dll --print-schema` prints the tables Entity Framework expects,
to compare against the database.
