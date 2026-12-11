# Configuring DeepSeek as the LLM in ARTEX

ARTEX has no "DeepSeek" entry in the **Format** menu. DeepSeek offers two APIs that copy other
providers: one Anthropic-compatible and one OpenAI-compatible. In ARTEX you pick the matching
format and point the **Base URL** at DeepSeek.

| | Option A: Anthropic format (recommended) | Option B: OpenAI format |
|---|---|---|
| Format | **Anthropic** | **OpenAI (Chat Completions)** |
| Base URL | `https://api.deepseek.com/anthropic` | `https://api.deepseek.com` |
| Enables ARTEX's "DeepSeek" web-search source | **Yes** | No (DeepSeek's OpenAI endpoint rejects server-side tools) |
| When to choose | Default choice | If Option A fails the connection test, or you prefer the OpenAI protocol |

Both options use the same API key and the same model names.

---

## 1. Before you start

1. **Get an API key** at <https://platform.deepseek.com> → *API keys*. Add a small credit balance;
   ARTEX's agents use a lot of tokens.
2. **Start ARTEX**: `./run.sh` → <http://localhost:8787>, and log in.
3. **Know the models.** The ARTEX code references these DeepSeek models (as of this release):

   | Model | Use |
   |---|---|
   | `deepseek-v4-flash` | Faster and cheaper. Good for testing and for most workers |
   | `deepseek-v4-pro` | Stronger reasoning, slower and pricier. Good for the planner on harder targets |

   Model names change over time. Always click **↻ (Load available models from the API)** next to
   the Model field to see the current list for your key.

> **Privacy:** with DeepSeek active, everything the agents work with is sent to DeepSeek's servers
> in China. That includes target names and IPs, scan output, captured HTTP requests and responses,
> and findings. Use it for labs and test targets, and check your client contract before using it
> on a real engagement.

---

## 2. Option A: Anthropic format (recommended)

Go to **System → LLM → Model profiles → New model profile** and fill in:

| Field | Value |
|---|---|
| **Name** | `DeepSeek (Anthropic)` |
| **Format** | `Anthropic` |
| **API Key** | your DeepSeek key (`sk-…`) |
| **Model** | `deepseek-v4-flash`, or pick from the **↻** list |
| **Base URL** | `https://api.deepseek.com/anthropic` |
| Proxy | leave empty (direct connection) |
| Session routing header | `Off` |
| Expired session recovery | `Off` |
| Prompt cache key | `Off` |
| Custom User-Agent | leave empty |
| Context window (K) | `128` (raise it if DeepSeek's docs list a bigger window for your model) |
| Thinking switch / Thinking effort | leave at default at first; see section 5 |
| Rate limit per minute | e.g. `60`, so a burst of workers doesn't hit DeepSeek's rate limits |

Then:

1. Click **↻** next to Model. A list of `deepseek-…` models proves the key and URL work.
2. Click **Save**.
3. On the new profile's card, click **Test connection**. It should report success.
4. Click **Set as active**. New profiles are **not** activated automatically.

### Optional: turn on DeepSeek web search (Option A only)

Go to **System → Settings → Web search**:

1. Switch web search **on**.
2. Source: **DeepSeek (official)**.
3. Click **Test search**.

How this source behaves, per the ARTEX UI:
- It reuses the **active LLM profile**, so it only works while a DeepSeek **Anthropic-format** profile is active.
- Searches run **on DeepSeek's servers**. Each search costs an extra model call, **bypasses ARTEX's
  egress proxy**, and is **not recorded** in ARTEX's traffic log.
- Results contain titles and links only. The agent uses WebFetch to read a page.

To keep all agent web access inside ARTEX's own controls, leave web search off, or use
DuckDuckGo (`ddgs`, no key) instead.

---

## 3. Option B: OpenAI format

Go to **System → LLM → Model profiles → New model profile** and fill in:

| Field | Value |
|---|---|
| **Name** | `DeepSeek (OpenAI)` |
| **Format** | `OpenAI (Chat Completions)`. `Custom OpenAI-compatible` also works |
| **API Key** | your DeepSeek key |
| **Model** | `deepseek-v4-flash`, or pick from the **↻** list |
| **Base URL** | `https://api.deepseek.com` (if the test fails, try `https://api.deepseek.com/v1`) |
| Proxy / routing header / session recovery / cache key / User-Agent | same as Option A: empty or `Off` |
| Context window (K) | `128` |
| Output cap · max tokens | leave default. ARTEX already sets a large value because reasoning models write long internal thoughts before answering |
| Rate limit per minute | e.g. `60` |

Then **↻ → Save → Test connection → Set as active**, exactly as in Option A.

Don't use **OpenAI (Responses API)**. DeepSeek implements Chat Completions, not the Responses API.

---

## 4. Using both: failover with the LLM pool

You can keep both profiles, for example Option A as primary and Option B as backup.
In **System → LLM → LLM Pool · Failover**:

1. **Enable pool**.
2. Give the Anthropic profile the higher **Pool priority** (the one tried first).
3. If DeepSeek's Anthropic endpoint errors, ARTEX falls back to the OpenAI-format profile.

You can also mix providers here, e.g. DeepSeek first and an Anthropic or OpenAI key as fallback.

---

## 5. Tuning tips

- **Start with `deepseek-v4-flash`** for a first test; switch to `-pro` if the planner makes weak decisions.
- **Thinking / reasoning settings.** Leave them at their defaults first. If you turn on
  *Thinking switch* or *Thinking effort* and DeepSeek returns errors, turn them back off. Support for
  these parameters on DeepSeek's compatibility endpoints can change between releases.
- **Costs.** Set the *Input / Output / Cache* prices from DeepSeek's price page in the profile, and
  ARTEX will show what each task costs. Task token budgets can be set in `.env`
  (`ARTEX_TASK_BUDGET_TOKENS`, `ARTEX_INTENT_BUDGET_TOKENS`).
- **Rate limits.** If tasks stall with HTTP 429 errors, lower *Rate limit per minute* or the
  number of concurrent agents under **System Settings**.

---

## 6. Troubleshooting

| Symptom | Fix |
|---|---|
| **↻** returns "no models returned" or an error | Wrong key or Base URL. Re-check for a trailing space in the key; try the other Base URL variant listed above |
| HTTP 401 / "authentication" | Invalid key, or the DeepSeek account has no balance |
| HTTP 402 / "insufficient balance" | Top up the DeepSeek account |
| HTTP 404 | Base URL path wrong. Option A must end in `/anthropic`; Option B is the bare domain or `/v1` |
| HTTP 400 mentioning tools / `web_search` | Using DeepSeek web search with an OpenAI-format profile. Switch to Option A, or change the search source |
| HTTP 429 | Rate limited. Lower the per-minute limit or concurrency |
| Engine still says "no LLM provider configured" | You saved the profile but didn't click **Set as active** |
| Long pauses before each answer | Normal for reasoning models; use `-flash`, or lower the thinking effort |

To see the actual error from DeepSeek:

```bash
./run.sh logs        # Ctrl-C to leave
```

---

## 7. Verifying where the traffic goes (optional)

ARTEX itself sends nothing when idle; a network capture found zero external connections and zero
DNS lookups at startup. With DeepSeek active, the only expected outbound destinations are:

- `api.deepseek.com`: the model calls (and DeepSeek web search, if enabled)
- **your test targets**: the scans and requests the agents make

Anything else showing up in a capture during a task is worth investigating.
