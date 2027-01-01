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

`mini_ia.nim` é uma mini IA que entende somente do vps-agent: não conversa, não mexe em autenticação nem HTTPS e não liga nada na VPS real. A API isolada calcula sugestões de intervalo (15–60 s) e cooldown (120–600 s); o supervisor não aplica essas sugestões. Pesos ternários -1/0/+1 empacotados 5 por byte; sem dados, mantém o padrão atual (30 s / 300 s).

A disponibilidade da frota na checagem atual não é recompensa causal
para o intervalo da próxima checagem. O supervisor usa o intervalo fixo
original de 30 s e registra apenas observações de saúde do host em
`mini_ia.observations.jsonl`: schema 1, timestamp, RAM disponível/total
e percentual, swap total/usada e carga. Métricas indisponíveis são nulas,
não zero; nenhuma identificação de serviço, payload, credencial ou dado
de jogo é registrada. `action_applied=false` e `reward=null`. O arquivo
é local, limitado a 16 MiB, sem apagar histórico. Falha do log não altera
o funcionamento do supervisor.

O histórico antigo `mini_ia.log` permanece intacto, mas o supervisor
não o carrega nem treina pesos com o sinal de disponibilidade.
A API explícita de mini IA continua disponível separadamente; não há
mudança em reinícios, cooldown, probes, alertas, autenticação ou rede.

## Validade das métricas do host

A telemetria de `/proc` mantém as chaves numéricas existentes e acrescenta `ram_valid`, `swap_valid`, `load_valid` e `uptime_valid`. Só interprete números quando a flag associada for verdadeira; zero com flag falsa é ausência de amostra, não leitura real. Uma VPS sem swap informa zero com `swap_valid: true`. Quando RAM indisponível, a interface mostra `desconhecido` e o supervisor não alimenta o ajuste ternário nem emite alerta de RAM baseado em dados inventados.

Teste local: `nim c -r tests/test_system_metrics.nim` e `nim c -r tests/test_host_observer.nim` (fixtures de `/proc` e leitura real no Linux; sem iniciar o daemon).
