# Using colibri from an agent

colibri runs a language model **locally on this PC**. The model and its context size are the user's choice; `colibri_status` / `colibri-agent.cmd status` shows the current one.
You can send it prompts and get answers back. It is private (nothing leaves the machine) and free, but often **slow**.

In the commands below, `<colibri>` is the folder that holds `Colibri.bat` and `colibri-agent.cmd`.

| Fact | Value |
|---|---|
| Speed | Depends on the PC and the model. On a CPU, writing is often a few to ~10 tokens/second (a 500-token answer can take a minute or more), and a long prompt can take a minute or two to read before the first word. |
| Concurrency | 1 request at a time. Others wait in a queue (max 8, 300 s queue timeout). |
| Cold start | If the server is off, the first call starts it: 10–60 s extra. |
| Good for | Second opinions, drafting, summarising or translating text you pass in, private data that must not go to a cloud model. |
| Not good for | Many rapid calls, very long outputs, anything time-critical. |

There are three ways to call it. Use the first one you have.

---

## 1. MCP tools (Codex, Antigravity: once connected from the Colibri.bat menu)

If your tool list contains `colibri_ask`, use the tools below. The server is named `colibri`.

### `colibri_ask`
Sends a prompt and returns the answer as text, followed by a `---` line and a JSON metadata line.

| Argument | Type | Required | Meaning |
|---|---|---|---|
| `prompt` | string | yes | The question or task. Include all the context the model needs: it cannot see your files or conversation. |
| `session` | string | no | Conversation name (`A-Z a-z 0-9 _ - .`, max 64). Keeps history across calls. Omit for a one-off call. |
| `system` | string | no | System instruction. Stored with the session and reused on later calls. |
| `max_tokens` | integer | no | Answer length limit. Default 1024. Keep it modest (200–800) because of the speed. |
| `think` | boolean | no | Let the model reason first. Slower. Default `false`. |

The metadata includes `finish_reason` (`length` means the answer was cut by `max_tokens`), `seconds`, `tokens_per_second`, `usage` and `history_dropped_messages`.

### `colibri_sessions`
Lists stored conversations: name, turns, last question, file path. No arguments.

### `colibri_reset`
Deletes a stored conversation (`session` argument) so the next call with that name starts fresh.

### `colibri_status`
Whether the server is running, the model id, context size and the request queue. No arguments.

---

## 2. Command line (any agent that can run shell commands)

```powershell
<colibri>\colibri-agent.cmd ask "your prompt" --session my-task --max-tokens 400
```

- The answer is printed to **stdout**. Progress notes go to stderr, prefixed `[colibri-agent]`.
- Exit code `0` = success, `1` = error (message on stderr, prefixed `colibri-agent:`).
- `--json` prints the full result: answer plus metadata.
- `--system "..."` sets a system instruction. `--think` enables reasoning.
- Pass `-` as the prompt to read it from stdin, useful for long prompts or file contents:
  ```powershell
  Get-Content .\report.txt -Raw | <colibri>\colibri-agent.cmd ask - --session report-review
  ```
- Allow the command to run for **at least 10 minutes**. Do not kill it early.

Other commands:

```powershell
<colibri>\colibri-agent.cmd sessions          # list stored conversations (JSON)
<colibri>\colibri-agent.cmd show my-task      # print a conversation's history
<colibri>\colibri-agent.cmd reset my-task     # delete a conversation
<colibri>\colibri-agent.cmd status            # server state (JSON)
```

---

## 3. HTTP API (only if you cannot use 1 or 2)

OpenAI-compatible and Anthropic-compatible, local only.

| | |
|---|---|
| OpenAI base URL | `http://127.0.0.1:8000/v1` (`/chat/completions`, `/models`). The port is `port` in `setup.json`, 8000 by default. |
| Anthropic base URL | `http://127.0.0.1:8000` (`/v1/messages`) |
| Model id | Read it from `GET /v1/models` (`data[0].id`). The user can switch models from the menu, so do not hard-code it. |
| Auth | `Authorization: Bearer <key>` or `x-api-key: <key>` |
| Key | Read it from colibri's `setup.json`, field `env.COLI_API_KEY`: `%LOCALAPPDATA%\colibri\setup.json`, or `<colibri>\.colibri-data\colibri\setup.json` when colibri keeps its data in its own folder. Do not hard-code or print it: the user may change it. |

```powershell
$setup = "$env:LOCALAPPDATA\colibri\setup.json"   # or <colibri>\.colibri-data\colibri\setup.json
$key = (Get-Content $setup -Raw | ConvertFrom-Json).env.COLI_API_KEY
$model = (Invoke-RestMethod http://127.0.0.1:8000/v1/models -Headers @{ Authorization = "Bearer $key" }).data[0].id
$body = @{ model = $model; max_tokens = 300
           messages = @(@{ role = 'user'; content = 'Hello' }) } | ConvertTo-Json -Depth 5
Invoke-RestMethod http://127.0.0.1:8000/v1/chat/completions -Method Post -TimeoutSec 900 `
  -Headers @{ Authorization = "Bearer $key" } -ContentType 'application/json; charset=utf-8' `
  -Body ([Text.Encoding]::UTF8.GetBytes($body))
```

The HTTP API is **stateless**: send the whole conversation every time. It does not start the server for you. If nothing answers on the port, use the command-line route (it starts the server) or ask the user.

---

## Conversation history and context

| Where | What is kept |
|---|---|
| `%LOCALAPPDATA%\colibri\control\agent-sessions\<session>.json` (or `<colibri>\.colibri-data\agent-sessions\`) | Each named session: system instruction, every user/assistant message, turn and token counts. Written only when you pass `session`. |
| colibri server | Nothing. It only sees the messages sent in each request. |
| Your own app | Your conversation with the user, kept by your app as usual. |

- The same `session` name always continues the same conversation, across calls, agents and restarts. Choose a name specific to the task, e.g. `codex-refactor-auth`, so you do not mix your history with another agent's.
- When a session grows past the model's context, the oldest turns are left out of the request (`history_dropped_messages` > 0). The file still keeps them.
- Call `colibri_reset` (or `reset`) when a task is finished, or when you want a clean start.

## Rules

- Do **not** stop, restart or reconfigure colibri, and do not edit `setup.json`. The user controls it through `Colibri.bat`.
- Do not print or log the API key.
- Send one request at a time and wait for it. Parallel calls only queue up.
- colibri cannot read files, browse or run tools. Put everything it needs into the prompt.
- Treat its answers as a draft or second opinion and check important facts yourself.

## Troubleshooting

| Symptom | Meaning / action |
|---|---|
| `API key sai hoac thieu (401)` | The key changed or is missing. Routes 1 and 2 read it automatically: retry once. With raw HTTP, re-read `setup.json`. |
| `Khong bat duoc colibri` / `RAM budget cannot hold` | Not enough free RAM to start the model (how much depends on the model). Tell the user to close heavy programs, then retry. |
| `Chua cai colibri` | colibri was never set up on this PC. Tell the user to run `START-HERE.bat` in the colibri folder once. |
| Long wait with no answer | Normal: the model is slow, or another request is ahead in the queue. Check `colibri_status` → `queue`. |
| `finish_reason: "length"` | The answer was cut off. Ask again with a higher `max_tokens`, or ask it to continue in the same session. |
