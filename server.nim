import std/[asynchttpserver, asyncdispatch, json, strutils, times, uri]
import probe, system_metrics, scrub, watchdog

const DashboardHtml = """<!DOCTYPE html>
<html lang="pt-BR">
<head>
    <meta charset="utf-8">
    <title>⚡ VPS-Agent-Nim // Sentinel & Fleet Orchestrator</title>
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <style>
        body { background: #070b12; color: #f0f6fc; font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', monospace; padding: 24px; margin: 0; }
        .container { max-width: 1100px; margin: 0 auto; }
        .card { background: #0f172a; border: 1px solid #1e293b; border-radius: 10px; padding: 20px; margin-bottom: 16px; box-shadow: 0 10px 25px rgba(0,0,0,0.4); }
        .tag { background: #22c55e; color: #030712; padding: 3px 10px; border-radius: 12px; font-weight: bold; font-size: 12px; }
        .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 14px; margin-bottom: 20px; }
        .metric { background: #162036; padding: 14px; border-radius: 8px; border: 1px solid #22314e; }
        .metric-title { font-size: 11px; text-transform: uppercase; color: #94a3b8; font-weight: 700; margin-bottom: 4px; }
        .metric-val { font-size: 22px; font-weight: 800; color: #38bdf8; font-family: monospace; }
        table { width: 100%; border-collapse: collapse; font-size: 13px; font-family: monospace; }
        th { text-align: left; padding: 10px; border-bottom: 1px solid #334155; color: #94a3b8; font-size: 11px; text-transform: uppercase; }
        td { padding: 10px; border-bottom: 1px solid rgba(51, 65, 85, 0.4); }
        .online { color: #4ade80; font-weight: bold; }
        .offline { color: #f87171; font-weight: bold; }
        pre { background: #030712; padding: 12px; border-radius: 6px; overflow-x: auto; color: #38bdf8; font-size: 12px; }
    </style>
</head>
<body>
    <div class="container">
        <div class="card">
            <div style="display:flex; justify-content:space-between; align-items:center;">
                <h2>⚡ VPS-Agent-Nim <span class="tag">ZERO-GC ORC</span></h2>
                <div id="clock" style="font-family: monospace; color: #94a3b8;">--:--:--</div>
            </div>
            <p style="color:#94a3b8; font-size: 13px;">Orquestrador autônomo e sentinela do cluster de 18 bots nativos em Nim 2.2.</p>
            
            <div class="grid">
                <div class="metric">
                    <div class="metric-title">Frota Online</div>
                    <div class="metric-val" id="val-fleet">--/--</div>
                </div>
                <div class="metric">
                    <div class="metric-title">RAM VPS</div>
                    <div class="metric-val" id="val-ram">-- MB</div>
                </div>
                <div class="metric">
                    <div class="metric-title">Load Average</div>
                    <div class="metric-val" id="val-load">--</div>
                </div>
                <div class="metric">
                    <div class="metric-title">Ouro Total</div>
                    <div class="metric-val" id="val-gold">-- gp</div>
                </div>
            </div>

            <h3>🤖 Status da Frota de Bots</h3>
            <table>
                <thead>
                    <tr>
                        <th>Bot</th>
                        <th>Porta</th>
                        <th>Status</th>
                        <th>Kills</th>
                        <th>Ouro</th>
                        <th>Latência</th>
                    </tr>
                </thead>
                <tbody id="fleet-tbody">
                    <tr><td colspan="6" style="text-align:center;">Carregando telemetria...</td></tr>
                </tbody>
            </table>
        </div>
    </div>

    <script>
        async function update() {
            try {
                const res = await fetch('/api/fleet');
                const data = await res.json();
                
                document.getElementById('clock').innerText = new Date().toLocaleTimeString();
                document.getElementById('val-fleet').innerText = `${data.online_bots}/${data.total_bots}`;
                document.getElementById('val-ram').innerText = data.host.ram_valid ? `${data.host.ram_used_mb} MB (${data.host.ram_percent}%)` : 'Desconhecido';
                document.getElementById('val-load').innerText = data.host.load;
                
                let totalGold = 0;
                let rows = '';
                data.bots.forEach(b => {
                    totalGold += b.total_gold;
                    rows += `
                        <tr>
                            <td><strong>${b.name}</strong> <span style="color:#64748b;">(${b.id})</span></td>
                            <td>${b.port}</td>
                            <td class="${b.online ? 'online' : 'offline'}">${b.online ? 'ONLINE' : 'OFFLINE'}</td>
                            <td>${b.total_kills.toLocaleString()}</td>
                            <td>${b.total_gold.toLocaleString()} gp</td>
                            <td>${b.response_time_ms} ms</td>
                        </tr>
                    `;
                });
                document.getElementById('val-gold').innerText = totalGold.toLocaleString() + ' gp';
                document.getElementById('fleet-tbody').innerHTML = rows;
            } catch (e) {}
        }
        setInterval(update, 3000);
        update();
    </script>
</body>
</html>"""

proc runServer*(prober: BotFleetProber, watchdog: WatchdogController, scrubber: DataScrubber, port: int) {.async.} =
  var server = newAsyncHttpServer()

  proc cb(req: Request) {.async, gcsafe.} =
    let path = req.url.path
    var headers = newHttpHeaders([
      ("Access-Control-Allow-Origin", "*"),
      ("Access-Control-Allow-Methods", "GET, POST, OPTIONS"),
      ("Access-Control-Allow-Headers", "Content-Type, Authorization"),
      ("X-Content-Type-Options", "nosniff"),
      ("X-Frame-Options", "DENY")
    ])

    if req.reqMethod == HttpOptions:
      await req.respond(Http200, "", headers)
      return

    if path == "/api/health" or path == "/health" or path == "/livez":
      headers.add("Content-Type", "text/plain; charset=utf-8")
      await req.respond(Http200, "OK - VPS-Agent-Nim Sentinel & Fleet Orchestrator Running (Zero-GC ORC)", headers)
      return

    if path == "/api/status":
      headers.add("Content-Type", "application/json; charset=utf-8")
      let m = collectSystemMetrics()
      let body = %*{
        "engine": "Native Nim 2.2 ORC",
        "service": "vps-agent-nim",
        "status": "online",
        "host": m.toJson()
      }
      await req.respond(Http200, $body, headers)
      return

    if path == "/api/fleet":
      headers.add("Content-Type", "application/json; charset=utf-8")
      let results = await prober.probeAll()
      let m = collectSystemMetrics()
      var online = 0
      var botsArray = newJArray()
      for r in results:
        if r.online: online.inc()
        botsArray.add(r.toJson())

      let payload = %*{
        "updated_at": $now(),
        "total_bots": results.len,
        "online_bots": online,
        "host": m.toJson(),
        "bots": botsArray
      }
      let scrubbed = scrubber.deepScrub(payload)
      await req.respond(Http200, $scrubbed, headers)
      return

    if path.startsWith("/api/restart"):
      headers.add("Content-Type", "application/json; charset=utf-8")
      var service = ""
      try:
        for key, val in decodeQuery(req.url.query):
          if key == "service": service = val
      except CatchableError:
        discard

      if service.len > 0 and prober.isAllowedService(service):
        let ok = restartService(service)
        let body = %*{"service": service, "restarted": ok}
        await req.respond(Http200, $body, headers)
      elif service.len > 0:
        await req.respond(Http403, "{\"error\": \"Service not in monitored allowlist\"}", headers)
      else:
        await req.respond(Http400, "{\"error\": \"Missing service query param\"}", headers)
      return

    if path == "/" or path == "":
      headers.add("Content-Type", "text/html; charset=utf-8")
      await req.respond(Http200, DashboardHtml, headers)
      return

    await req.respond(Http404, "Not Found", headers)

  echo "🌐 [Agent HTTP] Servidor de telemetria e API ativo em http://0.0.0.0:", port
  await server.serve(Port(port), cb, "0.0.0.0")
