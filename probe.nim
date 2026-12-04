import std/[asyncdispatch, httpclient, json, times, strutils]

type
  BotProbe* = object
    id*: string
    name*: string
    port*: int
    url*: string
    serviceName*: string
    checkStall*: bool

  ProbeResult* = object
    id*: string
    name*: string
    port*: int
    serviceName*: string
    checkStall*: bool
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
    BotProbe(id: "huntera", name: "⚔️ Huntera Idle", port: 3000, url: "http://127.0.0.1:3000/api/status", serviceName: "huntera-bot.service", checkStall: true),
    BotProbe(id: "tibiaidle", name: "🛡️ Tibia Idle", port: 3001, url: "http://127.0.0.1:3001/api/status", serviceName: "tibidle.service", checkStall: true),
    BotProbe(id: "leveling", name: "🏹 Leveling Idle", port: 3003, url: "http://127.0.0.1:3003/api/status", serviceName: "leveling-bot.service", checkStall: true),
    BotProbe(id: "pokelegacy", name: "🐲 PokeLegacy", port: 3005, url: "http://127.0.0.1:3005/api/status", serviceName: "pokelegacy.service", checkStall: true),
    BotProbe(id: "pokeidle", name: "⚡ PokeIdle", port: 3006, url: "http://127.0.0.1:3006/api/status", serviceName: "pokeidle.service", checkStall: true),
    BotProbe(id: "pokeidleworld", name: "🗺️ PokeIdleWorld", port: 3007, url: "http://127.0.0.1:3007/api/status", serviceName: "pokeidleworld.service", checkStall: false),
    BotProbe(id: "kickminer", name: "🟢 Kick Miner", port: 3009, url: "http://127.0.0.1:3009/api/status", serviceName: "kick-miner.service", checkStall: false),
    BotProbe(id: "twitchminer", name: "🟣 Twitch Miner", port: 3010, url: "http://127.0.0.1:3010/api/status", serviceName: "twitch-miner.service", checkStall: false),
    BotProbe(id: "restream", name: "📡 Restream Relay", port: 3011, url: "http://127.0.0.1:3011/api/status", serviceName: "restream.service", checkStall: false),
    BotProbe(id: "luxidle", name: "🌟 Lux Idle", port: 3012, url: "http://127.0.0.1:3012/api/status", serviceName: "luxidle.service", checkStall: false),
    BotProbe(id: "farmbot", name: "🌾 Farm Ricochet", port: 3013, url: "http://127.0.0.1:3013/api/status", serviceName: "farmbot.service", checkStall: false),
    BotProbe(id: "poketrue", name: "⚡ PokeTrue", port: 3014, url: "http://127.0.0.1:3014/api/status", serviceName: "poketrue.service", checkStall: true),
    BotProbe(id: "pokepixel", name: "🎮 PokePixel", port: 3015, url: "http://127.0.0.1:3015/api/status", serviceName: "pokepixel.service", checkStall: false),
    BotProbe(id: "lichess", name: "♟️ Lichess Bot", port: 3016, url: "http://127.0.0.1:3016/api/status", serviceName: "lichess-bot.service", checkStall: false),
    BotProbe(id: "manafoot", name: "⚽ ManaFoot Online", port: 3017, url: "http://127.0.0.1:3017/api/status", serviceName: "manafoot-bot.service", checkStall: false),
    BotProbe(id: "valoridle", name: "⚡ Valor Idle", port: 3099, url: "http://127.0.0.1:3099/api/status", serviceName: "valor-idle-bot.service", checkStall: false),
    BotProbe(id: "baiak", name: "🔥 Baiak Idle", port: 8090, url: "http://127.0.0.1:8090/api/status", serviceName: "baiak-bot.service", checkStall: true)
  ])

func isAllowedService*(prober: BotFleetProber, serviceName: string): bool =
  for p in prober.probes:
    if p.serviceName == serviceName:
      return true
  return false

func getUInt64(node: JsonNode, default: uint64 = 0): uint64 =
  if node.isNil or node.kind != JInt:
    return default
  try:
    let val = node.getBiggestInt(0)
    if val < 0: return default
    return val.uint64
  except CatchableError:
    return default

proc probeSingle*(p: BotProbe): Future[ProbeResult] {.async.} =
  result.id = p.id
  result.name = p.name
  result.port = p.port
  result.serviceName = p.serviceName
  result.checkStall = p.checkStall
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
    result.game = j{"game"}.getStr(j{"name"}.getStr("Unknown"))

    if j.hasKey("accounts") and j["accounts"].kind == JArray:
      result.activeAccounts = j["accounts"].len
      for a in j["accounts"]:
        result.totalKills += getUInt64(a{"kills"})
        result.totalGold += getUInt64(a{"gold"})
        result.totalExp += getUInt64(a{"exp"})
        let cb = a{"cb_state"}.getStr(a{"status"}.getStr(""))
        if cb.len > 0:
          result.cbStates.add(cb)
    elif j.hasKey("totalGold"):
      result.totalGold = getUInt64(j{"totalGold"})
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
    "service_name": r.serviceName,
    "check_stall": r.checkStall,
    "online": r.online,
    "game": r.game,
    "active_accounts": r.activeAccounts,
    "total_kills": r.totalKills,
    "total_gold": r.totalGold,
    "total_exp": r.totalExp,
    "cb_states": r.cbStates,
    "response_time_ms": r.responseTimeMs
  }
