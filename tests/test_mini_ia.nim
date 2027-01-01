import std/[unittest, os, strutils]
import ../mini_ia

suite "mini IA vps-agent":
  test "empacotamento ternario sem erro":
    let bytes = novaMiniIaVps().pesosEmpacotados()
    check bytes.len == 2
    check desempacotarTernario(bytes, 8) ==
      @[-1, 1, -1, 1, 1, 1, 1, 0]
  test "sem dados mantem padrao 30s/300s":
    let a = novaMiniIaVps().ajustar(MedidasVps())
    check a.intervaloChecagemSec == 30
    check a.cooldownRestartSec == 300
  test "bots offline apertam a checagem, no limite":
    let a = novaMiniIaVps().ajustar(MedidasVps(
      botsOffline: 16, totalBots: 16, ramPercent: 40.0,
      falhasWatchdog: 5))
    check a.intervaloChecagemSec >= 15
    check a.intervaloChecagemSec < 30
    check a.cooldownRestartSec > 300
    check a.cooldownRestartSec <= 600
  test "aprendizado muda a saida":
    var ia = novaMiniIaVps()
    let m = MedidasVps(botsOffline: 10, totalBots: 16,
                       ramPercent: 80.0, falhasWatchdog: 5)
    let antes = ia.ajustar(m).intervaloChecagemSec
    ia.aprender(m, saida = 0, funcionou = false)
    ia.aprender(m, saida = 0, funcionou = false)
    check ia.ajustar(m).intervaloChecagemSec != antes
  test "log persistente: aprender grava e carregar retoma":
    let log = getTempDir() / "mini_ia_log_test_vps-agent-nim.log"
    removeFile(log)
    var ia = carregarMiniIaVps(log)  # ausente = iniciais, sem crash
    check ia.pesos == novaMiniIaVps().pesos
    let m = MedidasVps(botsOffline: 10, totalBots: 10, ramPercent: 100.0, falhasWatchdog: 5)
    ia.aprender(m, saida = 0, funcionou = false)
    ia.aprender(m, saida = 0, funcionou = false)
    let conteudo = readFile(log)
    check conteudo.contains("ts=")
    check conteudo.contains("entradas=")
    check conteudo.contains("ajuste=0")
    check conteudo.contains("resultado=ruim")
    check conteudo.contains("pesos=")
    let retomada = carregarMiniIaVps(log)
    check retomada.pesos == ia.pesos
    check retomada.ajustar(m).intervaloChecagemSec == ia.ajustar(m).intervaloChecagemSec
    writeFile(log, conteudo & "linha corrompida pesos=zz\n")
    check carregarMiniIaVps(log).pesos == ia.pesos
    removeFile(log)
  test "API explicita persiste rotulo fornecido pelo teste":
    let log = getTempDir() / "mini_ia_loop_vps.log"
    removeFile(log)
    var ia = carregarMiniIaVps(log)
    let m = MedidasVps(botsOffline: 0, totalBots: 16, ramPercent: 50.0)
    discard ia.ajustar(m)  # API isolada, nao o supervisor
    ia.aprender(m, saida = 0, funcionou = true)
    check readFile(log).contains("resultado=bom")
    check carregarMiniIaVps(log).pesos == ia.pesos
    removeFile(log)
