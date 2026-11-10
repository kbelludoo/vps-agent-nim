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
