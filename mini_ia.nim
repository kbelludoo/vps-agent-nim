## Mini IA especialista somente do vps-agent: nao conversa, nao
## mexe em autenticacao nem HTTPS e nao liga nada na VPS real.
## So ajusta parametros internos -- intervalo de checagem da
## frota e cooldown de restart -- a partir de bots offline, RAM,
## falhas do watchdog e carga, dentro de limite com numero.
## Pesos ternarios -1/0/+1 (1,58 bit), empacotados 5 por byte.
import std/math
when not defined(js):
  import std/[os, strutils, times]

const Entradas = 4
const Saidas = 2

type
  MedidasVps* = object
    botsOffline*: int
    totalBots*: int
    ramPercent*: float
    falhasWatchdog*: int
  AjusteVps* = object
    intervaloChecagemSec*: int  ## 15..60 (clamp)
    cooldownRestartSec*: int    ## 120..600 (clamp)
  MiniIaVps* = object
    pesos*: array[Saidas, array[Entradas, int]]
    logPath*: string  ## "" = sem log; carregar* usa mini_ia.log

proc novaMiniIaVps*(): MiniIaVps =
  ## Linha 0 = intervalo, linha 1 = cooldown.
  ## Colunas: fracao offline, RAM, falhas, frota grande.
  result.pesos = [[-1, 1, -1, 1],
                  [1, 1, 1, 0]]

proc normalizar(m: MedidasVps): array[Entradas, float] =
  result[0] = if m.totalBots > 0:
                clamp(m.botsOffline.float / m.totalBots.float,
                      0.0, 1.0)
              else: 0.0
  result[1] = clamp(m.ramPercent / 100.0, 0.0, 1.0)
  result[2] = clamp(m.falhasWatchdog.float / 5.0, 0.0, 1.0)
  result[3] = clamp(m.totalBots.float / 20.0, 0.0, 1.0)

proc pontuar(ia: MiniIaVps, saida: int,
             x: array[Entradas, float]): float =
  for i in 0 ..< Entradas:
    case ia.pesos[saida][i]
    of 1: result += x[i]
    of -1: result -= x[i]
    else: discard

proc ajustar*(ia: MiniIaVps, m: MedidasVps): AjusteVps =
  ## Sem dados (frota vazia, RAM 0) devolve o padrao atual:
  ## checagem a cada 30s, cooldown de restart de 300s.
  let x = normalizar(m)
  result.intervaloChecagemSec = clamp(
    30 + int(round(pontuar(ia, 0, x) * 15.0)), 15, 60)
  result.cooldownRestartSec = clamp(
    300 + int(round(pontuar(ia, 1, x) * 150.0)), 120, 600)

proc registrarLog*(ia: MiniIaVps, m: MedidasVps, saida: int, funcionou: bool)

proc aprender*(ia: var MiniIaVps, m: MedidasVps, saida: int,
               funcionou: bool) =
  if saida < 0 or saida >= Saidas: return
  let x = normalizar(m)
  let passo = if funcionou: 1 else: -1
  for i in 0 ..< Entradas:
    if x[i] >= 0.5:
      ia.pesos[saida][i] = clamp(ia.pesos[saida][i] + passo, -1, 1)
  ia.registrarLog(m, saida, funcionou)

proc empacotarTernario*(pesos: openArray[int]): seq[byte] =
  var i = 0
  while i < pesos.len:
    var valor = 0
    var potencia = 1
    for j in 0 ..< 5:
      if i + j < pesos.len:
        valor += (clamp(pesos[i + j], -1, 1) + 1) * potencia
      potencia *= 3
    result.add(byte(valor))
    i += 5

proc desempacotarTernario*(bytes: openArray[byte],
                           quantidade: int): seq[int] =
  for b in bytes:
    var valor = int(b)
    for _ in 0 ..< 5:
      if result.len >= quantidade: return
      result.add(valor mod 3 - 1)
      valor = valor div 3

proc pesosEmpacotados*(ia: MiniIaVps): seq[byte] =
  var todos: seq[int]
  for s in 0 ..< Saidas:
    for i in 0 ..< Entradas: todos.add(ia.pesos[s][i])
  empacotarTernario(todos)

## --- Log persistente ---
## Ao aprender, anexa uma linha legivel em mini_ia.log (caminho
## em logPath) para IA ou programador ler depois; ao carregar,
## retoma os pesos da ultima linha valida, entao reiniciar nao
## perde o que ela coletou. Formato da linha:
## ts=<epoch> entradas=<csv normalizado> ajuste=<saida>
## resultado=bom|ruim pesos=<hex ternario empacotado>
## Sem segredo: so medidas normalizadas do proprio programa.
const LogPadrao* = "mini_ia.log"

when defined(js):
  proc registrarLog*(ia: MiniIaVps, m: MedidasVps, saida: int,
                     funcionou: bool) = discard
  proc carregarMiniIaVps*(logPath = LogPadrao): MiniIaVps =
    novaMiniIaVps()
else:
  proc pesosHex(ia: MiniIaVps): string =
    for b in ia.pesosEmpacotados():
      result.add(toHex(int(b), 2).toLowerAscii())

  proc registrarLog*(ia: MiniIaVps, m: MedidasVps, saida: int,
                     funcionou: bool) =
    if ia.logPath.len == 0: return
    var csv: seq[string]
    for v in normalizar(m):
      csv.add(formatFloat(v, ffDecimal, 3))
    let linha = "ts=" & $int(epochTime()) &
      " entradas=" & csv.join(",") &
      " ajuste=" & $saida &
      " resultado=" & (if funcionou: "bom" else: "ruim") &
      " pesos=" & ia.pesosHex() & "\n"
    try:
      let f = open(ia.logPath, fmAppend)
      f.write(linha)
      f.close()
    except CatchableError:
      discard  # log nunca derruba o programa

  proc carregarMiniIaVps*(logPath = LogPadrao): MiniIaVps =
    ## Ausente ou corrompido = pesos iniciais, sem crash.
    result = novaMiniIaVps()
    result.logPath = logPath
    if not fileExists(logPath): return
    try:
      for linha in lines(logPath):
        let i = linha.rfind(" pesos=")
        if i < 0: continue
        let hex = linha[i + 7 .. ^1].strip()
        if hex.len != ((Saidas * Entradas + 4) div 5) * 2: continue
        var bytes: seq[byte]
        var ok = true
        for j in countup(0, hex.len - 2, 2):
          try:
            bytes.add(byte(parseHexInt(hex[j .. j + 1])))
          except ValueError:
            ok = false
            break
        if not ok: continue
        let pesos = desempacotarTernario(bytes, Saidas * Entradas)
        if pesos.len != Saidas * Entradas: continue
        var k = 0
        for s in 0 ..< Saidas:
          for e in 0 ..< Entradas:
            result.pesos[s][e] = pesos[k]
            inc k
    except CatchableError:
      discard
