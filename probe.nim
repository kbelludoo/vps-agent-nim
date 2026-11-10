import std/[asyncdispatch, httpclient, json, times, strutils]

type
  BotProbe* = object
    id*: string
    name*: string
    port*: int
    url*: string
    serviceName*: string

  ProbeResult* = object
    id*: string
    name*: string
    port*: int
    online*: bool
    game*: string
    activeAccounts*: int
    totalKills*: uint64
    totalGold*: uint64
    totalExp*: uint64
    cbStates*: seq[string]
    responseTimeMs*: int

  BotFleetProber* = ref object
    probes*: seq[BotProbe]

proc newBotFleetProber*(): BotFleetProber =
  result = BotFleetProber(probes: @[
    BotProbe(id: "huntera", name: "⚔️ Huntera Idle", port: 3000, url: "http://127.0.0.1:3000/api/status", serviceName: "bot-huntera.service"),
    BotProbe(id: "baiak", name: "🔥 Baiak Idle", port: 3001, url: "http://127.0.0.1:3001/api/status", serviceName: "bot-baiak.service"),
    BotProbe(id: "tibiaidle", name: "🛡️ Tibia Idle", port: 3002, url: "http://127.0.0.1:3002/api/status", serviceName: "bot-tibiaidle.service"),
    BotProbe(id: "poketrue", name: "⚡ PokeTrue", port: 3003, url: "http://127.0.0.1:3003/api/status", serviceName: "bot-poketrue.service"),
    BotProbe(id: "pokeidle", name: "⚡ PokeIdle", port: 3004, url: "http://127.0.0.1:3004/api/status", serviceName: "bot-pokeidle.service"),
    BotProbe(id: "lolidle", name: "🗡️ LoL Idle", port: 3005, url: "http://127.0.0.1:3005/api/status", serviceName: "bot-lolidle.service"),
    BotProbe(id: "luxidle", name: "🌟 Lux Idle", port: 3006, url: "http://127.0.0.1:3006/api/status", serviceName: "bot-luxidle.service"),
    BotProbe(id: "sigma", name: "🔮 Sigma Idle", port: 3007, url: "http://127.0.0.1:3007/api/status", serviceName: "bot-sigma.service"),
    BotProbe(id: "leveling", name: "🏹 Leveling Idle", port: 3008, url: "http://127.0.0.1:3008/api/status", serviceName: "bot-leveling.service"),
    BotProbe(id: "farmbot", name: "🌾 Farm Ricochet", port: 3009, url: "http://127.0.0.1:3009/api/status", serviceName: "bot-farmbot.service"),
    BotProbe(id: "pokelegacy", name: "🐲 PokeLegacy", port: 3010, url: "http://127.0.0.1:3010/api/status", serviceName: "bot-pokelegacy.service"),
    BotProbe(id: "pokeidleworld", name: "🗺️ PokeIdle World", port: 3011, url: "http://127.0.0.1:3011/api/status", serviceName: "bot-pokeidleworld.service"),
    BotProbe(id: "pokepixel", name: "🎮 PokePixel", port: 3012, url: "http://127.0.0.1:3012/api/status", serviceName: "bot-pokepixel.service"),
    BotProbe(id: "kickminer", name: "🟢 Kick Miner", port: 3013, url: "http://127.0.0.1:3013/api/status", serviceName: "bot-kickminer.service"),
    BotProbe(id: "twitchminer", name: "🟣 Twitch Miner", port: 3014, url: "http://127.0.0.1:3014/api/status", serviceName: "bot-twitchminer.service"),
    BotProbe(id: "lichess", name: "♟️ Lichess Bot", port: 3015, url: "http://127.0.0.1:3015/api/status", serviceName: "bot-lichess.service"),
    BotProbe(id: "restream", name: "📡 Restream Bot", port: 3016, url: "http://127.0.0.1:3016/api/status", serviceName: "bot-restream.service"),
    BotProbe(id: "template", name: "⚡ Template Master", port: 3099, url: "http://127.0.0.1:3099/api/status", serviceName: "nim-bot.service")
  ])

proc getUInt64(node: JsonNode, default: uint64 = 0): uint64 =
  try:
    if node.isNil: return default
    return node.getBiggestInt().uint64
  except CatchableError:
    return default

proc probeSingle*(p: BotProbe): Future[ProbeResult] {.async.} =
  result.id = p.id
  result.name = p.name
  result.port = p.port
  result.online = false
  result.game = ""
  result.activeAccounts = 0
  result.totalKills = 0
  result.totalGold = 0
  result.totalExp = 0
  result.cbStates = @[]

  var client = newAsyncHttpClient()
  defer: client.close()
  client.timeout = 2500

  let t0 = epochTime()
  try:
    let body = await client.getContent(p.url)
    result.responseTimeMs = int((epochTime() - t0) * 1000.0)
    let j = parseJson(body)
    result.online = true
    result.game = j{"game"}.getStr("Unknown")

    if j.hasKey("accounts") and j["accounts"].kind == JArray:
      result.activeAccounts = j["accounts"].len
      for a in j["accounts"]:
        result.totalKills += getUInt64(a{"kills"})
        result.totalGold += getUInt64(a{"gold"})
        result.totalExp += getUInt64(a{"exp"})
        let cb = a{"cb_state"}.getStr(a{"status"}.getStr(""))
        if cb.len > 0:
          result.cbStates.add(cb)
  except CatchableError:
    result.responseTimeMs = int((epochTime() - t0) * 1000.0)

proc probeAll*(prober: BotFleetProber): Future[seq[ProbeResult]] {.async.} =
  result = @[]
  for p in prober.probes:
    let res = await probeSingle(p)
    result.add(res)

proc toJson*(r: ProbeResult): JsonNode =
  result = %*{
    "id": r.id,
    "name": r.name,
    "port": r.port,
    "online": r.online,
    "game": r.game,
    "active_accounts": r.activeAccounts,
    "total_kills": r.totalKills,
    "total_gold": r.totalGold,
    "total_exp": r.totalExp,
    "cb_states": r.cbStates,
    "response_time_ms": r.responseTimeMs
  }
