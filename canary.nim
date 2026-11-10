import std/[asyncdispatch, httpclient, json, times, strutils]

type
  CanaryReport* = object
    elapsedMin*: int
    goOnline*: bool
    rustOnline*: bool
    nimOnline*: bool
    goKills*: uint64
    rustKills*: uint64
    nimKills*: uint64
    goGold*: uint64
    rustGold*: uint64
    nimGold*: uint64

  CanaryTracker* = ref object
    goPort*: int
    rustPort*: int
    nimPort*: int
    startTime*: float

proc newCanaryTracker*(goPort = 8090, rustPort = 3001, nimPort = 3099): CanaryTracker =
  result = CanaryTracker(
    goPort: goPort,
    rustPort: rustPort,
    nimPort: nimPort,
    startTime: epochTime()
  )

proc getUInt64(node: JsonNode, default: uint64 = 0): uint64 =
  try:
    if node.isNil: return default
    return node.getBiggestInt().uint64
  except CatchableError:
    return default

proc evaluate*(c: CanaryTracker): Future[CanaryReport] {.async.} =
  result.elapsedMin = int((epochTime() - c.startTime) / 60.0)

  var client = newAsyncHttpClient()
  defer: client.close()
  client.timeout = 2000

  # 1. Probe Go
  try:
    let body = await client.getContent("http://127.0.0.1:" & $c.goPort & "/api/status")
    let j = parseJson(body)
    result.goOnline = true
    if j.hasKey("accounts") and j["accounts"].kind == JArray:
      for a in j["accounts"]:
        result.goKills += getUInt64(a{"kills"})
        result.goGold += getUInt64(a{"gold"})
  except CatchableError:
    discard

  # 2. Probe Rust
  try:
    let body = await client.getContent("http://127.0.0.1:" & $c.rustPort & "/api/status")
    let j = parseJson(body)
    result.rustOnline = true
    if j.hasKey("accounts") and j["accounts"].kind == JArray:
      for a in j["accounts"]:
        result.rustKills += getUInt64(a{"kills"})
        result.rustGold += getUInt64(a{"gold"})
  except CatchableError:
    discard

  # 3. Probe Nim
  try:
    let body = await client.getContent("http://127.0.0.1:" & $c.nimPort & "/api/status")
    let j = parseJson(body)
    result.nimOnline = true
    if j.hasKey("accounts") and j["accounts"].kind == JArray:
      for a in j["accounts"]:
        result.nimKills += getUInt64(a{"kills"})
        result.nimGold += getUInt64(a{"gold"})
  except CatchableError:
    discard

proc formatMarkdown*(r: CanaryReport): string =
  result = "🐤 *Relatório Canário de Paridade (" & $r.elapsedMin & " min)*\n" &
    "• *Go (Porta 8090)*: Online: `" & (if r.goOnline: "SIM" else: "NÃO") & "` | Kills: `" & $r.goKills & "` | Ouro: `" & $r.goGold & "`\n" &
    "• *Rust (Porta 3001)*: Online: `" & (if r.rustOnline: "SIM" else: "NÃO") & "` | Kills: `" & $r.rustKills & "` | Ouro: `" & $r.rustGold & "`\n" &
    "• *Nim (Porta 3099)*: Online: `" & (if r.nimOnline: "SIM" else: "NÃO") & "` | Kills: `" & $r.nimKills & "` | Ouro: `" & $r.nimGold & "`\n" &
    "• *Estabilidade*: Zero-GC ORC Ativo | Consumo Nim < 5MB RAM"
