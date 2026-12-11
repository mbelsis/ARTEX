# Configuring Ollama Cloud as the LLM in ARTEX

Ollama Cloud runs open models (DeepSeek, GLM, Kimi, MiniMax, gpt-oss, Mistral and others) on
Ollama's servers. You pay per token, and you don't need a GPU or a local Ollama install.

| | |
|---|---|
| Format | **OpenAI (Chat Completions)**. `Custom OpenAI-compatible` also works. |
| Base URL | `https://ollama.com/v1` |
| API key | from <https://ollama.com/settings/keys> |
| Model | the model's name as Ollama lists it, or pick from the **↻** list |

> **Don't pick the `Ollama` format for Ollama Cloud.** In ARTEX that format means a *local* Ollama
> server: it's keyless by design and never sends your API key, so every request to the cloud fails
> with 401.

---

## 1. Before you start

1. **Create an account** at <https://ollama.com> and set up billing for cloud usage.
2. **Create an API key** at <https://ollama.com/settings/keys>. Keys don't expire. Revoke one
   there when you no longer need it, and never commit it to git.
3. **Check the key works** from your terminal before touching ARTEX:
   ```bash
   export OLLAMA_API_KEY='paste-your-key'
   curl -s https://ollama.com/v1/models -H "Authorization: Bearer $OLLAMA_API_KEY" | head -c 600; echo
   ```
   You should get JSON listing the available models. `401` means a wrong key.
4. **Check the data rules.** Everything the agents see on the target goes to Ollama: responses,
   source snippets, errors, any credentials you enter. That holds whatever model you pick.
   Chinese-origin models run on Ollama's servers, not their makers', but your data still goes to
   a third party (Ollama). Fine for the Juice Shop lab. For company applications, get approval
   first.

---

## 2. Create the profile in ARTEX

Open the model profile settings in the ARTEX console (the same place you created the DeepSeek
profile) and click **New profile**:

| Field | Value |
|---|---|
| **Name** | e.g. `Ollama Cloud – deepseek-v4-pro` (one profile per model makes comparing easy) |
| **Format** | `OpenAI (Chat Completions)` |
| **API Key** | your Ollama key |
| **Base URL** | `https://ollama.com/v1` |
| **Model** | click **↻** and pick from the list, or type the name exactly as listed (e.g. `deepseek-v4-pro`, `minimax-m3`) |
| Proxy | leave empty |
| Session routing header / Expired session recovery / Prompt cache key | `Off` |
| Custom User-Agent | leave empty |
| Context window (K) | `128`. Raise it only if Ollama lists a bigger window for that model. |
| Output cap · max tokens | leave the default |
| Rate limit per minute | e.g. `60`, so a burst of parallel workers doesn't hit Ollama's rate limits |

Then:
1. Click **↻** next to Model. A list of models proves the key and URL work.
2. Click **Save**.
3. On the new profile's card, click **Test connection**. It should report success.
4. Either click **Set as active** to make it the default for new tasks (new profiles are not
   activated automatically), or leave the active profile alone and pick this one per task
   (section 3).

If **↻** returns no models but the `curl` check in section 1 worked, type the model name by hand.
Use the exact `id` from the curl output.

---

## 3. Use it for one task only (recommended for comparing models)

You don't have to change the global default to try a model:

1. In **New task**, open **LLM config chain**.
2. Add the Ollama Cloud profile.
3. Optionally add a second profile below it as failover, e.g. DeepSeek Flash. It takes over if the
   first one runs out of quota or keeps failing.

To compare models fairly, run the **same goal** against the lab (`./run.sh lab down && ./run.sh lab
up` between runs, for a clean Juice Shop). Then compare **Findings** and **LLM token usage**.

---

## 4. Which model?

Prices are per 1 million tokens, from Ollama's price list (December 2026). Check the current list
before long runs.

ARTEX reuses most of its context, so about 90% of input tokens are **cached**. The cached-input
price matters most. A model without a cached price costs much more in practice.

The "Lab run" column is what one early Juice Shop snapshot would cost on each model: 1.9M input,
1.7M of them cached, 56k output. A full task typically uses **10–30×** that.

| Model | Input | Cached | Output | Lab run | Notes |
|---|---|---|---|---|---|
| `deepseek-v4.1-flash` | $0.30 | $0.006 | $1.20 | ~$0.14 | Cheap. Good for learning the tool. Half price off-peak. |
| `mimo-v2.6-pro` | $0.435 | $0.0036 | $0.87 | ~$0.14 | Very cheap cached input. |
| `mistral-large-4` | $0.70 | $0.07 | $2.10 | ~$0.38 | |
| `minimax-m3` | $0.60 | $0.12 | $2.40 | ~$0.46 | Strong at a moderate price. |
| `deepseek-v4-pro` | $1.32 | $0.044 | $3.96 | ~$0.56 | Strong. Half price off-peak. |
| `glm-5.4` | $1.40 | $0.26 | $4.40 | ~$0.97 | The expensive cached price adds up. |
| `kimi-k3.1-pro` | $2.00 | $0.20 | $10.00 | ~$1.30 | |
| `kimi-k3` | $3.00 | $0.30 | $15.00 | ~$1.96 | Most expensive. |

Suggestions:
- **Learning on the lab:** `deepseek-v4.1-flash`, off-peak if you can.
- **Better results:** `deepseek-v4-pro` or `minimax-m3`. Compare one against Flash on the same
  lab goal before you decide.
- **Avoid for agent work:** small models (`gpt-oss:20b`, `gemma4`, `nemotron`, and the `flash` or
  `small` variants of other models). They're cheap, but tend to loop or give up on multi-step
  attacks.

Always set a **task timeout**, and watch **LLM token usage** on the first runs.

---

## 5. Troubleshooting

| Symptom | Fix |
|---|---|
| **401** / "unauthorized" | Wrong or revoked key, or the profile uses the `Ollama` format, which never sends the key. Use `OpenAI (Chat Completions)`. |
| **404** | Wrong Base URL. It must be `https://ollama.com/v1`. ARTEX appends `/chat/completions` itself. |
| "model not found" | The model name doesn't match Ollama's exactly. Copy the `id` from the `/v1/models` curl output. |
| **402** / payment or quota errors | Set up billing or raise your limit in your Ollama account. |
| **429** | Rate limited. Lower **Rate limit per minute**, or run fewer tasks in parallel. |
| Errors mentioning tools or function calling | That model doesn't support tool calls well enough for ARTEX. Pick another model. |
| The engine says "no LLM provider configured" | The profile is saved but not active, and the task has no **LLM config chain**. Set one or the other. |
| Long pauses before each answer | Normal for reasoning models. Use a `flash` model, or lower the thinking effort in the profile. |

---

## 6. Local Ollama instead (data stays on your Mac)

To run a model on your own machine with the Ollama app, use the **`Ollama`** format:

1. Install Ollama on the Mac and pull a model, e.g. `ollama pull <model>`.
2. Add this line to `.env`, then run `./run.sh restart`:
   ```
   ARTEX_LLM_PRIVATE_ENDPOINTS=host.docker.internal:11434
   ```
   Without it, ARTEX refuses to contact private addresses: the model list and the connection test
   fail.
3. Create a profile with **Format** `Ollama`, **Base URL** `http://host.docker.internal:11434`,
   and no API key.

Nothing leaves your machine this way. But models small enough to run on a Mac are much weaker at
agent work than the cloud models above. See `docs/local-models.md` for the settings that matter
with local models.

---

## 7. Verifying where the traffic goes (optional)

With an Ollama Cloud profile active, a network capture during a task should show only two
outbound destinations:

- `ollama.com`: the model calls
- your approved test target: the agents' requests. The task's **Task egress** card confirms this
  side.

Anything else is worth investigating. ARTEX itself sends nothing when idle.
