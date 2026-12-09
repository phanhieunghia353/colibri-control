# Colibri Control

A terminal menu for running [colibri](https://github.com/JustVugg/colibri) on Windows: start and stop it, watch RAM, CPU and speed, read the server log, pick a model, set threads and the RAM budget, manage the API key, and let other agents (Codex, Antigravity, scripts) ask the local model.

This is an unofficial companion tool. It is not part of colibri and is not maintained by its authors. It only calls colibri's own `coli` commands and its local HTTP API.

> The menu's interface is in **Vietnamese**. Command-line actions and this README are in English.

## Requirements

- Windows 10 or 11 (Windows PowerShell 5.1, which every Windows has, or PowerShell 7).
- Python 3.10 or newer (colibri needs it too).
- colibri, set up once with its own `START-HERE.bat` (it picks a model that fits your PC, gets the engine and downloads the model).
- Recommended: [Windows Terminal](https://aka.ms/terminal). The old console works too, with simpler symbols.

## Install

1. Get colibri and set it up once, if you have not yet:
   ```powershell
   git clone https://github.com/JustVugg/colibri
   cd colibri
   .\START-HERE.bat
   ```
2. Put Colibri Control next to it, in one of three ways:
   - **Copy into the colibri folder** (simplest): copy `Colibri.bat`, `colibri-agent.cmd`, `AGENT-GUIDE.md` and the `menu` folder into the colibri folder, next to `START-HERE.bat`.
   - **Keep it in its own folder** and tell it where colibri is, once:
     ```powershell
     setx COLIBRI_HOME "D:\path\to\colibri"
     ```
     (open a new window afterwards so the variable is seen).
   - **Clone colibri inside this folder**, as a `colibri` subfolder next to `Colibri.bat`.

If Windows blocked the files after a download (Properties → "Unblock"), unblock them, or run `Get-ChildItem -Recurse | Unblock-File` in the folder.

## Use

Double-click `Colibri.bat`. Move with the arrow keys and Enter, or press the key shown next to each item:

| Key | Item |
|---|---|
| 1 / 2 / 3 | Start, stop, restart colibri |
| 4 | Open the chat in the browser |
| 5 | Chat in the terminal |
| 6 | Live dashboard: RAM, CPU, speed, queue |
| 7 | Live server log |
| 8 | `coli doctor` (checks the setup) |
| k | Connection & API key: addresses, key, connect Codex / Antigravity |
| t | CPU threads |
| m | Pick a model (GGUF files found in LM Studio's folders, `%USERPROFILE%\colibri-models` and folders you add) |
| g | RAM budget for colibri: automatic, or a fixed number of GB |
| 9 | Quit (asks whether to stop colibri) |
| 0 | Quit and leave colibri running for the browser and the API |

Closing the window with X stops colibri, unless you chose "0".

### Command line

```bat
Colibri.bat -Action start | stop | restart
Colibri.bat -Action status                     one status line
Colibri.bat -Action dash                       the dashboard, once
Colibri.bat -Action conn                       addresses and (masked) API key
Colibri.bat -Action threads [-Value 12]        show or set CPU threads (default: colibri chooses)
Colibri.bat -Action models                     list the GGUF models found
Colibri.bat -Action use-model -Value 2         use model 2 from the list (or a path to a .gguf file)
Colibri.bat -Action folders                    folders searched for models
Colibri.bat -Action add-folder -Value D:\models    add one (remove-folder removes it)
Colibri.bat -Action ram [-Value 16]            show the RAM budget, or fix it at 16 GB (auto: automatic)
```

## Agents and scripts

`colibri-agent.cmd` lets other programs ask the local model, with named conversations kept on disk:

```powershell
.\colibri-agent.cmd ask "Summarise this in 3 lines: ..." --session my-task --max-tokens 400
.\colibri-agent.cmd status
```

It also runs as an MCP server, so Codex, Antigravity and other MCP clients get a `colibri_ask` tool. Add it to the client's config yourself (replace the path with where the `menu` folder is). The menu's **Connection & API key** screen then shows them as connected; it never edits these files.

Codex, `%USERPROFILE%\.codex\config.toml`:

```toml
[mcp_servers.colibri]
command = 'py'
args = ['-3', '-X', 'utf8', 'C:\path\to\menu\colibri_agent.py', 'mcp']
startup_timeout_sec = 30
tool_timeout_sec = 1800
```

Antigravity, `%USERPROFILE%\.gemini\antigravity\mcp_config.json` (inside `"mcpServers"`):

```json
"colibri": { "command": "py", "args": ["-3", "-X", "utf8", "C:\\path\\to\\menu\\colibri_agent.py", "mcp"] }
```

If `py` is not found, use the full path to `python.exe` as the command and drop `-3`. The key is read from colibri's `setup.json` on every call, so a new key needs no change here. The long `tool_timeout_sec` is on purpose: a local model can take minutes to answer.

[AGENT-GUIDE.md](AGENT-GUIDE.md) is written for agents: hand it to one so it knows how to call colibri.

## Where things are kept

- colibri's own setup (`setup.json`, logs) stays where colibri keeps it: `%LOCALAPPDATA%\colibri`, or `COLI_SETUP_HOME` if you set it.
- The menu's own files (agent conversations, extra model folders) go in `%LOCALAPPDATA%\colibri\control`.
- Portable mode: if the colibri folder has a `.colibri-data` folder, everything lives there instead, and nothing goes to AppData.

The API key is generated and stored by colibri in `setup.json`. The menu shows it masked; it is never written anywhere else.

## Troubleshooting

| Problem | What to do |
|---|---|
| "Khong tim thay colibri" | The launcher cannot find colibri: see *Install*, step 2. |
| "Máy này chưa cài colibri" | colibri was never set up on this PC: run `START-HERE.bat` in the colibri folder once. |
| "Khong tim thay Python 3.10+" | Install Python from <https://www.python.org/downloads/> (or `winget install Python.Python.3.12`), then open the menu again. |
| Boxes or `?` instead of symbols | Use Windows Terminal, or set `CCTL_GLYPHS=ascii` (or `fancy`) to choose the symbol set. |
| colibri does not start: RAM | Close heavy programs, or lower the model / RAM budget (`g`). |

## License

MIT, see [LICENSE](LICENSE). colibri itself is a separate project under its own license.
