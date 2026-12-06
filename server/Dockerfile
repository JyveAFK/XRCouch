FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src
COPY XRCouch.Server/XRCouch.Server.csproj XRCouch.Server/
RUN dotnet restore XRCouch.Server/XRCouch.Server.csproj
COPY XRCouch.Server/ XRCouch.Server/
RUN dotnet publish XRCouch.Server/XRCouch.Server.csproj -c Release -o /app

FROM mcr.microsoft.com/dotnet/aspnet:10.0
WORKDIR /app
COPY --from=build /app .
ENV Urls=http://0.0.0.0:8080
EXPOSE 8080
ENTRYPOINT ["dotnet", "XRCouch.Server.dll"]
