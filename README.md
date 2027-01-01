# ⚡ VPS Agent Nim — Watchdog & Fleet Sentinel Orchestrator

Daemon autônomo e orquestrador ultra-leve para cluster de 18 bots em **Nim 2.2** com modelo de memória ORC (`--mm:orc`).
Substitui as versões anteriores em Go e Rust com **100% de paridade**, consumindo **menos de 4 MB de RAM** e compilando em segundos via Zig.

🌐 **Live Telemetry & Dashboard:** [https://kbelludoo.github.io/vps-agent-nim/](https://kbelludoo.github.io/vps-agent-nim/)

---

## 🚀 Capacidades & Paridade 100%

- **Telegram Command Listener Interativo:** Responde a `/status`, `/bots`, `/ram`, `/ouro`, `/restart <bot>` e perguntas em linguagem natural ("como tá a memória?").
- **Sentinel de Anomalias & Stalls:** Detecta estagnação de progresso (se $\Delta\text{ Kills} = 0$ por 10 minutos com o bot online, sinaliza travamento e reinicia).
- **Auto-Recovery Watchdog:** Reinicia automaticamente serviços `systemd` caídos (`bot-<id>.service`) com rate limiting de segurança e proteção anti-loop.
- **Data Scrubber com Regex:** Anonimiza IPs da Oracle Cloud (OCI Ashburn/SP), emails, nomes de usuário e Bearer tokens de todos os payloads de telemetria.
- **REST API HTTP Assíncrona:** Endpoints nativos `/api/health`, `/api/status`, `/api/fleet`, `/api/restart?service=<id>` e Dashboard Web inline.
- **Canary Tracker:** Monitoramento de paridade em tempo real entre implementações Go, Rust e Nim.

---

## 📦 Compilação Cruzada (Linux x86_64 via Zig)

```powershell
nim c --os:linux --cpu:amd64 --gcc.exe:zigcc-linux-gnu.bat --gcc.linkerexe:zigcc-linux-gnu.bat -d:ssl -d:release -o:vps-agent-linux-nim main.nim
```

## 🛠️ Deploy na VPS (systemd)

```bash
sudo cp vps-agent.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now vps-agent
```

## Mini IA especialista (1,58 bit)

`mini_ia.nim` é uma mini IA que entende somente do vps-agent: não conversa, não mexe em autenticação nem HTTPS e não liga nada na VPS real. A partir de bots offline, RAM e falhas do watchdog, ela ajusta o intervalo de checagem da frota (limite 15–60 s) e o cooldown de restart (limite 120–600 s). Pesos ternários -1/0/+1 empacotados 5 por byte; sem dados, mantém o padrão atual (30 s / 300 s).

Log persistente: ao aprender, a mini IA anexa uma linha legível em `mini_ia.log` (`ts=<epoch> entradas=<csv normalizado> ajuste=<saída> resultado=bom|ruim pesos=<hex ternário>`), para IA ou programador ler depois; ao abrir, ela relê o log e retoma os pesos da última linha válida, sem perder o que coletou ao reiniciar. Para zerar o aprendizado, apague o `mini_ia.log` (ausente ou corrompido = pesos iniciais, sem erro). Aprendizado ligado no loop do supervisor: cada checagem registra se a frota estava toda online, com falhas do watchdog como entrada.

## Validade das métricas do host

A telemetria de `/proc` mantém as chaves numéricas existentes e acrescenta `ram_valid`, `swap_valid`, `load_valid` e `uptime_valid`. Só interprete números quando a flag associada for verdadeira; zero com flag falsa é ausência de amostra, não leitura real. Uma VPS sem swap informa zero com `swap_valid: true`. Quando RAM indisponível, a interface mostra `desconhecido` e o supervisor não alimenta o ajuste ternário nem emite alerta de RAM baseado em dados inventados.

Teste local: `nim c -r tests/test_system_metrics.nim` (fixtures de `/proc` e leitura real no Linux).
