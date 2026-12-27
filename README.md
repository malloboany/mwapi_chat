<p align="center">
  <img src="assets/logo.png" alt="MWAPI Chat logo" width="112">
</p>

# MWAPI Chat

**An AI chat client for MWAPI, Sub2API gateways and compatible AI APIs, built with Flutter for Android, iOS and macOS.**

Use your existing MWAPI API keys or connect another compatible gateway to chat with compatible AI models, generate images, search the web, work with files, and organize conversations from your phone or Mac. The app offers eight interface languages and supports conversations in the languages available to your model.

[English](#english) · [العربية](#العربية) · [Get an MWAPI API key](https://api.mwapi.dev/register?aff=4AS2TTMKGU9B) · [Sub2API](https://github.com/Wei-Shaw/sub2api) · [Releases](https://github.com/malloboany/mwapi_chat/releases)

## English

### Built for MWAPI and Sub2API users

[Sub2API](https://github.com/Wei-Shaw/sub2api) is an open-source AI API gateway that brings access to multiple AI providers together through a unified service. It manages API keys, upstream accounts, model routing, quotas and usage accounting. [MWAPI](https://api.mwapi.dev/register?aff=4AS2TTMKGU9B) is the hosted gateway built on Sub2API that this app connects to.

MWAPI Chat brings that gateway to a dedicated mobile and macOS interface. If you already use MWAPI with developer tools or other AI clients, you can reuse your existing MWAPI API key here and access the models and allowance associated with it. Chat and image requests use the same gateway and count against the corresponding account or key according to the service's configuration.

| Component | Role |
| --- | --- |
| [Sub2API](https://github.com/Wei-Shaw/sub2api) | Upstream open-source gateway and API architecture |
| [MWAPI](https://api.mwapi.dev/register?aff=4AS2TTMKGU9B) | Hosted service that provides API keys, access to models, balance and usage information |
| MWAPI Chat | Flutter client for everyday conversations, images, files, web research and AI workspaces |

The default connection is MWAPI (`https://api.mwapi.dev/v1`). You can also use your own Sub2API deployment or another service that provides a compatible API by selecting its preset or entering a custom Base URL. Every saved key belongs to its own gateway and protocol. See [`lib/gateway.dart`](lib/gateway.dart) and [`lib/mwapi.dart`](lib/mwapi.dart) for configuration and request routing.

MWAPI Chat is an independently maintained client. For upstream gateway documentation and issues, visit the [Sub2API repository](https://github.com/Wei-Shaw/sub2api).

### Get started

1. Create an account using the [MWAPI registration link](https://api.mwapi.dev/register?aff=4AS2TTMKGU9B), or sign in if you already have one.
2. Obtain an MWAPI API key from your account. If you already have a key for the models you want to use, you can reuse it.
3. Check [GitHub Releases](https://github.com/malloboany/mwapi_chat/releases) for available app builds, or [build from source](#build-from-source).
4. Open the app with MWAPI selected by default, give your key a recognizable name, and paste it into the setup screen.
5. Tap **New chat** or **Temporary chat** on Home, then select a model and start chatting. Open Settings → Balance and usage to check the current key's balance and usage.

If you use Sub2API, run your own gateway or already use MWAPI, [star this repository](https://github.com/malloboany/mwapi_chat) to follow development, and [open an issue](https://github.com/malloboany/mwapi_chat/issues) to share feedback, request integration support or report a compatibility issue. Please remove credentials and private data from any report.

### Gateway settings and supported services

Open **Settings → Gateway settings** to view the current connection, switch between saved connections, or add a gateway and API key. A single saved key is active automatically. The first-launch setup also offers provider selection and a link to the MWAPI portal. Existing keys from older versions automatically retain MWAPI as their gateway.

| Service | API Base URL | Chat protocol |
| --- | --- | --- |
| [MWAPI](https://api.mwapi.dev/register?aff=4AS2TTMKGU9B) (default) | `https://api.mwapi.dev/v1` | Sub2API automatic |
| [Self-hosted Sub2API](https://github.com/Wei-Shaw/sub2api) | Your HTTPS gateway URL | Sub2API automatic |
| [OpenRouter](https://openrouter.ai/docs/quickstart) | `https://openrouter.ai/api/v1` | OpenAI Chat Completions |
| [OpenAI](https://platform.openai.com/docs/api-reference/introduction) | `https://api.openai.com/v1` | OpenAI Chat Completions |
| [Anthropic](https://platform.claude.com/docs/en/api/overview) | `https://api.anthropic.com/v1` | Anthropic Messages |
| [DeepSeek](https://api-docs.deepseek.com/) | `https://api.deepseek.com` | OpenAI Chat Completions |
| [WandAPI](https://wandapi.ai/docs/config/general) | `https://wandapi.ai/v1` | Anthropic Messages |

For a custom connection, enter the service's API Base URL and select Sub2API automatic, OpenAI Chat Completions or Anthropic Messages according to its documentation. A bare Sub2API host receives `/v1` automatically; the other modes use the exact API prefix you enter. Use HTTPS and omit credentials, query parameters and full operation paths such as `/chat/completions`.

Each service requires its own key. The app keeps the gateway associated with the key and uses its credentials only for that gateway. If you continue an existing conversation on another gateway, the app asks before sending its saved context. Model availability, tools, attachments, streaming and image generation vary by service and model; the presets follow the providers' documented interfaces. Balance and usage is available in Settings for Sub2API connections exposing `/v1/usage`. Provider-specific balance APIs and the OpenAI Responses and native Gemini protocols are not currently implemented.

### Features

| Feature | What you can do |
| --- | --- |
| Gateways and multiple API keys | Select compatible services or a custom Base URL, and name, add, rename and switch between keys |
| AI chat | Choose a model, stream replies, stop requests, retry and copy formatted answers |
| Attachments | Send photos, PDFs, Word documents and supported text files |
| Image generation and editing | Generate images from a prompt, edit a reference with GPT Image, and render SVG drawings |
| Chat search | Filter saved chats by project, model or date and open the matching message |
| Model comparison | Ask two to four models, save the comparison, or continue from a selected reply |
| Favorites and export | Tag saved messages and reports, and export chats and comparisons to Markdown or PDF |
| Usage and budgets | See local usage by key and model, and track gateway-supplied daily costs |
| Scheduled tasks | Schedule reminders and reports locally or run reports on an optional self-hosted worker |
| Backup and sync | Export or restore encrypted backups and merge compatible changes over WebDAV |
| Web search | Search and read public web pages with source links in replies |
| Deep Research | Plan several research queries, read independent sources and synthesize a cited report |
| File retrieval and analysis | Retrieve relevant document passages, analyze CSV/TSV and Excel tables, and inspect local references |
| Code Interpreter | Run a bounded local Python subset over calculations and table data, inspect code and execution output |
| Document Generation | Generate and download real Word, Excel, PowerPoint, PDF, CSV, text and Markdown files |
| Memory | Save, edit and forget durable preferences used across chats |
| Projects | Organize chats with shared instructions and reference files |
| Voice | Dictate messages, read replies aloud and conduct turn-based voice conversations |
| Advanced Artifacts | Edit, preview, export and keep multiple versions of HTML, SVG, Markdown and code |
| OCR | Extract text from images and scanned PDF pages with a compatible vision model |
| Prompt Library | Save, search and reuse templates with optional variables |
| MCP | Discover and invoke approved remote Streamable HTTP MCP tools |
| Custom Assistants | Reusable instructions, model preferences and MCP access |
| Smart Model Routing | Select a suitable model and retry eligible gateway errors |
| Conversation Branching | Fork, edit or regenerate while retaining the original conversation |
| Firebase (Android, iOS) | Analytics, Crashlytics and FCM push notifications with a local configuration |
| Usage and balance | Check wallet or quota information, request counts, token usage and costs |
| Local history and privacy | Reopen or delete conversations and start temporary chats without saved history or memory |
| Appearance | Eight interface languages with RTL for Arabic, language-aware message layout, light and dark themes |

#### App settings

Choose an interface language during first-launch setup or under **Settings → App language**. Settings is available from the home toolbar or the **More** menu in a chat. Start with Arabic or English, or select any of the six added languages.

- Phase one adds Latin American Spanish, Brazilian Portuguese and French.
- Phase two adds Indonesian, Hindi and Simplified Chinese.

The app saves your choice on this device and switches the interface immediately. Arabic uses right-to-left navigation. Chat messages keep their original language, and dictation and read-aloud have their own settings. The app bundles Tajawal for Arabic and Latin text and uses the platform’s fonts for other scripts. [Tajawal license](assets/fonts/tajawal/OFL.txt)

Edit the English reference and the matching translation keys in [the ARB catalogs](lib/l10n/). Keep placeholder names the same across languages. Run `flutter gen-l10n` to regenerate the Dart strings. Flutter reports any missing messages in `.dart_tool/untranslated_l10n.json` and uses English for missing translations. If you edit operating-system text, also run `dart tool/generate_platform_strings.dart` to regenerate the Apple permission descriptions and Android notification labels from the same catalogs. System resources follow the device language.

The bottom of Settings displays the installed version, build number and the author’s LinkedIn link.

#### API keys and models

- At least one key is required. Add multiple keys from MWAPI groups or other configured gateways, and manage them from the key selector at the top of a conversation. The last remaining key cannot be deleted.
- Each key remembers its last selected model, and each conversation remembers its last key and gateway through that association. Older conversations without a saved key use the first stored key. A previously stored single key is migrated automatically. The key list masks saved key values and identifies malformed keys for correction.
- Models are fetched using the current key through `GET /v1/models`. You can also enter a model ID manually. Available models and capabilities depend on the gateway and key group.

#### Conversations and attachments

- Text responses support Markdown headings, lists, tables, code and clickable links, with a button for copying the original reply.
- Attach one image or file per message. Attachments are saved with the conversation. Follow-up replies can use recent attachments, relevant excerpts from older files, or an older image or PDF when the question refers to it and it fits the request.
- Long chats automatically summarize older turns and send the summary with the latest messages through Chat Completions or Messages. The app estimates the request size using the model's context limit when the gateway provides it. The complete transcript remains available in the history, search, export and backups. A summary update uses a separate request to the selected model and gateway and can add time and usage charges. Saved chats cache summaries on the device, and temporary chats keep them in memory for the current session.

| File type | Limit and behavior |
| --- | --- |
| JPEG, PNG, GIF, WebP | Up to 5 MB. Requires a vision-capable model. |
| PDF | Up to 10 MB. Local text retrieval with page references is available on iOS, macOS and Android 15+. Original PDF delivery remains available on earlier Android versions, scanned or partially readable documents, and visual questions, subject to model support. |
| Word (`.docx`) | Extract up to 2 MB of text for local document retrieval. |
| UTF-8 text, Markdown, JSON, code | Up to 2 MB of text, with full context for small files and targeted excerpts for larger files. |
| CSV, TSV, Excel (`.xlsx`) | Analyze tables locally, including Excel worksheets with shared strings and cached formula values. Up to 2 MB of extracted data and 200,000 cells per table input/workbook. |

The general file limit is 10 MB. Legacy `.xls` and `.doc`, PowerPoint, archives, audio and video attachments are currently unsupported.

- Conversations are saved automatically in a local SQLite database. On launch, the app shows a brief logo animation. Home centers the logo above **New chat** and **Temporary chat**, with **Conversation history** underneath. The history opens on a separate page where you can search, reopen, or delete saved chats. The sidebar also links to history, projects, custom assistants, model comparison, favorites, usage, and scheduled tasks. Its footer shows the app version and author link. Open **Settings** to manage memory, keys and gateways. The chat toolbar shows the model selector. Use **More** for web settings, the prompt library, smart routing, export, and project actions when available. Tap a project name to manage its instructions and shared files, or use its chat or temporary-chat icon to start a new conversation in that project.
- Delete individual conversations from the history, or use Settings → Delete all conversations to clear general and project conversations together. Both actions ask for confirmation. Shared project files, saved memories, projects and keys are preserved.
- Use the temporary-chat icon beside the model selector to change the mode of a new chat while keeping its draft and attachments. The icon disappears when you send the first message. Temporary (Incognito) chats keep their turns, attachments and replies in the running app only. They do not read or update saved memory, in general chats or projects. A temporary project chat can still use that project's instructions and shared files. Returning home, opening another chat or closing the app discards the temporary conversation. The selected API gateway and any enabled web tools still receive the applicable request data.
- Streaming uses server-sent events (SSE) where supported. Regular JSON responses also work. Stop a request during generation or web search to retain a partial reply. In regular chats, your messages stay in the history if a connection fails. A stream that only sends keepalive pings times out after five minutes without model events. You can retry with streaming or select a retry without streaming to request a regular JSON response. Each retry may incur another charge. Debug builds log request phases, timing and event counts without logging conversation or credential values.

#### Image generation, editing and SVG drawings

- Supported image-model IDs include `gpt-image-*`, `dall-e-*` and Grok image models. These generate an image through `POST /v1/images/generations` and require a gateway exposing a compatible image-generation endpoint. On MWAPI, use an OpenAI or Grok group with image-generation permissions.
- With a `gpt-image-*` model selected, attach one PNG, JPEG or WebP reference up to 5 MB and describe the edit. You can also reuse a generated image via **Use as reference image**. The app sends a multipart request to the selected gateway’s `POST /v1/images/edits` endpoint. Check model and edit endpoint access with your gateway. [OpenAI Images API](https://developers.openai.com/api/reference/resources/images/methods/edit)
- Generated images appear in the chat with save and share controls, and are retained in regular conversation history. Later model requests contain a text placeholder for each generated image.
- SVG code returned in a reply can be rendered as a drawing. View its original code, share it or save it as a PNG with a white background. Saving may require photo or storage permissions depending on the platform.

#### Chat search and model comparison

- Open **Chat search** from the **Conversation history** page. Search saved titles and both user and assistant messages locally, including conversations in projects. Matches support English case and common Arabic letter and diacritic variants. Filter by project, model ID, or the conversation’s last-updated date. Search shows up to 100 previews and opens a match at the highlighted message when one exists. Attachment contents and temporary chats are outside the search.
- Open **Compare models**, select two to four text models, and enter a question. The model picker uses the only saved key automatically and offers a key and gateway selector when multiple keys exist. Replies arrive independently and display side by side on wider screens. Each selected gateway receives the question and may bill one request. Save a comparison to reopen it from the history button on the comparison screen. Continue from a reply to create a saved thread with the original question, the chosen reply, and its model and saved key. A restored comparison can be opened and exported even when its original key is unavailable.

#### Favorites, export and budgets

- Save a message, search result, or report from its bookmark action. Open **Favorites** to browse and filter by tags. Linked chat bookmarks open the original conversation or message. Deleting a conversation removes its linked bookmarks.
- Export chats and comparisons to Markdown or PDF from their export action. Source links are optional. For chat attachments, the ZIP contains the document and attached or generated files. Extracted Word and Excel inputs are packaged as text and JSON respectively. The ZIP allows up to 25 MB of uncompressed content and PDF uses the existing native 40-page renderer.
- Open **Usage and budgets** for counts and returned tokens by key and model on this device. The ledger counts successful app operations and omits temporary chats. Where Sub2API exposes a daily USD cost, set a daily budget for that key. The app checks configured budgets while active, limits gateway polling to once every five minutes per key and shows one in-app alert per day when the threshold is reached. Gateway cost data can include requests made outside the app.

#### Scheduled tasks

Open **Scheduled tasks** from the sidebar. Set a date and time and choose once, daily or weekly. For a model report, enter a prompt and select a text model. The picker uses the only saved key automatically and offers a selector when multiple keys exist. The app keeps the latest successful report and last run status. You can run reports on demand from the task menu. Up to 12 tasks can be saved on a device.

Reports run when the app is active. On return, each overdue schedule runs once and advances to its next occurrence. Enable system reminders to queue up to four upcoming alerts per active schedule on Android, iOS and macOS. Opening the app refreshes the reminder queue. The operating system controls delivery timing and Android may clear pending alarms on restart. Firebase setup is optional for these local reminders.

For reports that must run while the app is closed, open **Scheduled tasks → Server reports** and connect your self-hosted worker over HTTPS. Server jobs are separate from device jobs. The server stores prompts and the latest successful report, uses its own configured gateway key, and polls due jobs through your cron or system timer. Daily and weekly server schedules repeat at fixed 24-hour and 168-hour intervals. Optional report completion push on Android and iOS uses Firebase with explicit opt-in per job. See the [report worker setup](services/reports/README.md).

#### Encrypted backup and WebDAV sync

- Open **Settings → Backup and sync**, generate or paste a recovery key and export a `.mwbackup` file. Save the recovery key separately and enter it when restoring. The app encrypts and authenticates snapshots on the device with AES-256-GCM. A snapshot supports up to 32 MB of serialized data.
- A snapshot contains saved chats, attachments, projects, memories, prompt templates, artifact revisions, favorites and saved comparisons. API keys, MCP credentials, temporary chats, scheduled tasks, unsaved comparisons, usage and budget records, report service tokens and device preferences are outside the snapshot. Restoring from a file replaces the backed-up data after confirmation.
- For cross-device sync, use the same recovery key and full HTTPS file URL on both devices, such as `https://example.com/dav/mwapi.mwbackup`. The WebDAV folder must already exist. The server must support GET, conditional PUT and a strong ETag, with optional Basic authentication. Select **Sync now** on each device. The app transfers encrypted snapshots and merges independent changes after the devices have established a shared version. Independently created records with colliding IDs are reassigned with their references. Concurrent appends to an otherwise unchanged chat can also merge when the chat has no position-based artifact revisions. Overlapping changes the app cannot safely combine still require choosing a full copy. The merge baseline stores row digests locally. The app can restore earlier v1 backups and writes v2 backups for the expanded data set.

#### Web search and live tools

- Choose automatic web search, search every message, Deep Research or turn web access off using the web control in the chat’s **More** menu. The setting is saved on the device.
- Compatible models can call `web_search` and `web_fetch` through Claude Messages or OpenAI Chat Completions. The app retrieves public results, reads pages and returns source links with the reply. When a model rejects tool calling, the app can fetch public information for relevant queries or links and use it as context.
- Search uses DuckDuckGo HTML by default, with Bing RSS and DuckDuckGo Lite as fallbacks. An optional Brave Search API key can be added in the search settings and is stored securely.
- The web reader retrieves accessible text and HTML over HTTPS. JavaScript-rendered sites, authentication-protected pages and binary files may require other tools. Requests have destination and redirect validation, timeouts, size limits and call limits.
- Token usage across model-tool rounds and source references are saved with the reply when available.

#### Deep Research, document retrieval and table analysis

- **Deep Research.** Select the mode from the chat’s **More** menu and enter a research topic. The selected model proposes two to four public search queries, the app searches them and reads up to six distinct public pages, then the model synthesizes a report with citations, conflicts and retrieval gaps. The interface shows progress and supports cancellation. Planning and synthesis use separate model requests and their token usage is combined. Results depend on search availability and readable pages.
- **Document retrieval (RAG).** Files attached to the current conversation and active project are indexed locally using Arabic/English keyword normalization and relevance ranking. Large text files use bounded excerpts with file, line, worksheet or PDF page references. The model can request additional excerpts using `search_files`. Models without tool support still receive automatic retrieval results. References used in replies are saved locally and expandable below the answer. PDF text extraction uses PDFKit on Apple platforms and the Android PDF text API on Android 15 or later, up to 300 pages and 500,000 text characters. Scanned PDFs and other cases requiring an original document use the compatible model's PDF input. OCR is a separate capability.
- **Table analysis.** Upload a CSV, TSV or XLSX file to a conversation or project and ask for totals, averages, counts, grouping, min/max or an exact-value filter. Calculations run locally over parsed rows via `analyze_table`, with automatic numeric profiles available to models without tools. The first populated row is treated as headers. Blank and nonnumeric cells are reported separately. Excel uses cached formula values and recognizable date formats. Grouped results include up to 100 groups and report truncation when applicable. Ask for a chart or dashboard to generate an interactive HTML Artifact based on the calculated results.

#### Code Interpreter and Document Generation

- **Code Interpreter.** Ask a compatible model to calculate or analyze data with Python. The `run_code` tool runs a bounded Python-syntax subset in a separate Dart isolate. It supports numbers, strings, lists, indexing, assignments, comprehensions, conditional statements, loops, selected built-ins and selected `math` and `statistics` functions. For table questions, the model can select a local CSV/TSV/XLSX file and worksheet through its reference ID; up to 20,000 cells are supplied as `headers` and `rows`, with cell values as strings. Larger tables can still use `analyze_table`. Execution has no host filesystem, network, OS, package installation, arbitrary imports, user-defined functions or native Python libraries such as pandas. Limits include 12,000 code characters, 100,000 execution steps, a two-second execution budget (plus parsing and isolate overhead), bounded exact integers and output/collection/memory limits. Inspect the actual code, output and errors below the reply. A Run button on Python code blocks also enables manual execution, including on models without tool calling.
- **Document Generation.** Ask for a downloadable Word (`.docx`), Excel (`.xlsx`), PowerPoint (`.pptx`), PDF, CSV, TXT or Markdown file. The `create_document` tool creates the bytes on the device from structured content. Word supports sections, paragraphs and tables; Excel supports typed cells and multiple worksheets; PowerPoint supports titled slides with bullet points; PDF uses native Android and Apple text rendering, with a 40-page limit. The files contain no macros, external resource connections or active spreadsheet formulas. Strings are written as text in worksheets and formula-like CSV strings are escaped. Up to four files can be generated per reply, with a 5 MB limit per file and 10 MB combined. Models without tool calling can supply a structured `mwapi-document` block. Generated files are shown with a download/save action; code results and generated files are saved with regular chats, and discarded with temporary chats unless the user explicitly saves a file. Tool results returned to the model contain the filename and metadata rather than the generated binary.

For example: ask the model “Use Python to calculate the mean and standard deviation of 12, 18, 25, 31 and 39. Then create an Excel workbook and a one-page Word report with the results.” Check the code execution card and download both files.

#### Assistants, MCP, routing and branches

- Open **Settings → Assistants, routing and MCP** to create named assistants with reusable instructions, an optional preferred model from the current catalog and an MCP access switch. Start an assistant from the sidebar; its instructions are retained with the conversation.
- Add a remote MCP server by its HTTPS Streamable HTTP endpoint and optional bearer token. The client negotiates the 2025-11-25, 2025-06-18 or 2025-03-26 handshake versions, discovers tools, and processes JSON or SSE replies. Test connection lists discovered tools. Up to four enabled servers and 40 tools are exposed per reply, with bounded response sizes. The app requests approval showing the destination and arguments before any model-initiated MCP call. Server results are treated as data, redirects are rejected, and bearer credentials are stored in platform secure storage. Temporary chats keep MCP disabled.
- Enable smart model routing to heuristically rank the current key's catalog based on image/PDF and reasoning needs. Up to three models are attempted for eligible rate-limit or upstream service errors, only before output begins or a tool has executed. An explicit assistant model preference remains fixed, and the app never switches API keys or gateways automatically.
- Use Branch from here, Edit message in new branch or Regenerate reply in new branch on a saved conversation bubble. Confirm **Branch from here** to continue from the selected message in a separate chat. Confirm **Regenerate reply in new branch** to request a new answer in a branch that starts before the original reply. The local branch copies the chosen prefix, project association, assistant instructions, attachments, generated files and relevant Artifact revisions in a transaction. The original remains available in history. Branching is available for saved conversations.

#### Firebase on Android and iOS

- Register the Android application ID `dev.mwapi.client.mwapi_chat` in Firebase and place the downloaded configuration at `android/app/google-services.json`. It is ignored by Git. The Google Services and Crashlytics Gradle plugins apply when the configuration exists; the Firebase BoM supplies Analytics, Crashlytics and Cloud Messaging. Source builds without the file can still run.
- In the Firebase console activate Google Analytics for the project and view Crashlytics reports. Settings includes Notification permission on configured iOS devices and Android 13 or later. Tap it to grant permission or open system settings if notifications are disabled. Android 13+ requests notification permission on first configured launch. Cloud Messaging requires a compatible device with Google Play services. Notification payloads and data messages containing title/body can display via the app's notification channel.
- Analytics uses app-owned feature events and automatic SDK metrics. Custom chat events are skipped in temporary chats. Dart error reporting sends only an exception category and function names; chat text, prompts, API keys, server credentials and FCM tokens are excluded from app-generated telemetry. The native Crashlytics SDK also reports native crashes on Android and iOS. macOS still runs without Firebase configuration.

- **iPhone/iPad.** Register the bundle identifier `dev.mwapi.client.mwapiChat` in Firebase and download `ios/Runner/GoogleService-Info.plist` (ignored by Git). Xcode resolves Firebase 12.19.2 using Swift Package Manager, embeds the local plist when present, and links Firebase Core, Analytics Core (without advertising ID support), Crashlytics and Messaging. Firebase is initialized when the plist matches the bundle identifier. Notification permission is available directly in Settings. The project enables Push Notifications capability and background remote notifications. For a signed device build, enable Push Notifications for the App ID in Apple Developer and upload the APNs authentication key in Firebase Project Settings → Cloud Messaging. Check the Google Analytics integration in Firebase Project Settings → Integrations. The app enables collection in its SDK, and the project must be linked to Analytics for reporting. The Crashlytics build phase uploads dSYMs from configured device builds.

#### Memory, projects, voice and Artifacts

- **Memory.** Enable or disable memory from **Settings → Memory**, and add, edit or forget entries. Supported models can also update memory at your request. Saved entries live in the app's local database and are included in regular chat context when memory is enabled. Manual management remains available for models without memory tool support.
- **Projects.** Create projects with a name, shared instructions and up to eight reference files totaling 15 MB. Start or move conversations into a project to use those references in replies. Deleting a project removes its instructions and references and returns its conversations to the general list.
- **Voice.** Use the microphone for dictation, edit the recognized text and send it. The headset opens a full-screen voice conversation. Tap the large microphone to begin. An animated waveform and short status indicate listening, waiting and playback. The back button stops the audio session and returns to the conversation, where the spoken turns are available as text. The app saves regular voice turns in chat history and keeps temporary voice turns only in the running app. Settings → Voice and speech lets you choose Arabic or English for dictation, and automatic language detection, Arabic or English for reading replies aloud. These preferences are saved on the device. Availability depends on platform speech services, installed languages and microphone permissions. On Android, Settings → Voice and speech always offers shortcuts to text-to-speech settings, the voice-data installer, and [Google's speech engine on Google Play](https://play.google.com/store/apps/details?id=com.google.android.tts). The same controls are available in **Voice setup and language downloads** when a voice is unavailable. On Apple devices, manage system voices through device accessibility and speech settings. On Samsung, the manual path is Settings → General management → Text-to-speech → Preferred engine settings → Install voice data. Select Arabic, return to MWAPI Chat and tap the reply's speaker icon again.
- **Artifacts.** Open generated HTML pages and Markdown documents from cards, or open an Artifact from a code block. Preview HTML, SVG and Markdown, view or copy the code, and save files. HTML previews run in an isolated WebView with local JavaScript and restrictions on network access, navigation and file access. Artifact content is retained with the conversation. Edit the code directly, save a new version, switch between revisions, or restore an earlier revision as a new one. Temporary chat revisions remain in memory until the chat closes.
- **Real-time voice.** On the voice screen, complete sentences are read as streaming text arrives (or after a complete reply for non-streaming models). Tap Interrupt and speak to stop playback, cancel a pending reply and start a new spoken turn. Speech input and output use native STT/TTS and alternate to avoid microphone feedback.
- **OCR.** Attach an image or PDF, then tap **Extract text (OCR)** in the banner above the message field, or ask to extract text in your message. Readable PDF text layers are extracted locally when the platform supports them. Scanned PDFs are rendered to images (first six pages, up to 10 MB) and transcribed using the selected vision-capable model through your configured gateway; image OCR also uses that model. OCR may consume additional API requests. The selected model is asked to preserve readable parts of words and mark unreadable spans with `[…]`. Open **Extracted text** to preview or copy the result. Choose **Use** to add it to the message field after any existing draft text. The message stays in the composer for review.
- **Prompt Library.** Open the bookmarks button in chat or Prompt Library in Settings. Create, edit, search and delete saved templates. Tap a template in chat to insert it into the draft, filling variables such as `{{topic}}` first. Templates are stored locally and are independent of chat history.

#### Balance and usage

For Sub2API connections, Settings → Balance and usage fetches `GET /v1/usage` with the selected key. Depending on the gateway response, it shows balance, available quota, spending limits, expiration, daily and total requests, tokens and costs. Input and output token counts appear on two compact lines below the reply when the model returns them. The up arrow indicates input and the down arrow indicates output.

### Gateway API integration

| Endpoint | Purpose |
| --- | --- |
| `GET /v1/models` | List the models accessible with the selected key |
| `POST /v1/messages` | Claude-compatible chat, attachments, streaming and tools |
| `POST /v1/chat/completions` | OpenAI-compatible chat, attachments, streaming and tools |
| `POST /v1/images/generations` | Generate images using supported models |
| `POST /v1/images/edits` | Edit one reference image using GPT Image and a compatible gateway |
| `GET /v1/usage` | Retrieve key balance, limits and usage |

In Sub2API automatic mode the client uses Messages first and switches to Chat Completions for a model when the gateway explicitly rejects the Messages route for its group. It remembers that choice for the running client. Explicit OpenAI mode uses Chat Completions with Bearer authentication, while explicit Anthropic mode uses Messages with `x-api-key`. Other providers receive the same operation paths relative to their configured API Base URL. Model-generated text, conversation context, attachments and optional tool results travel through the gateway. Routing, model access and billing are determined by the service.

### Build from source

Requirements are Flutter 3.50.1 and Dart 3.14, or a compatible version, with the platform SDK configured for Android, iOS or macOS.

```sh
git clone https://github.com/malloboany/mwapi_chat.git
cd mwapi_chat
flutter pub get
flutter run
```

To run on macOS:

```sh
flutter run -d macos
```

To build Android:

```sh
flutter build apk --release
```

The APK is written to `build/app/outputs/flutter-apk/app-release.apk` and includes arm64-v8a, armeabi-v7a and x86_64.

- Release signing reads `android/key.properties`, including `storeFile`, `keyAlias`, and signing passwords. Keep this file and the keystore outside version control. The build falls back to the debug signing key if the release configuration is absent.
- Back up the release keystore and its passwords privately. Android updates must be signed with the same key. Switching from a debug-signed installation to a release-signed installation requires uninstalling the existing app, which removes its local data.
- Release Lint is disabled in [`android/app/build.gradle.kts`](android/app/build.gradle.kts) because Android Gradle Plugin 9.3 Lint fails under JDK 17.

For iOS release builds in Xcode, use the shared **Runner release** scheme or archive from **Runner**. Both schemes run Flutter's framework preparation before compiling Swift package plugins. When creating another scheme, retain the **Run Prepare Flutter Framework Script** build pre-action.

Run the local automated tests:

```sh
flutter test
```

Tests use local mock responses. To try your account with the real service, enter your key in the app, open Settings → Balance and usage, and send a message with a supported model.

### Privacy and repository security

- API keys are entered by the user and saved in platform secure storage (Apple Keychain or storage protected by Android Keystore). Gateway requests use HTTPS and use only the key assigned to that connection. API keys are kept out of third-party search and external image-download requests; authenticated model and usage requests do not follow redirects. Image downloads check the destination origin again after each redirect.
- Conversations, attachments, project files and memories are stored locally in SQLite and may contain private information. Model requests include relevant conversation data, project context and enabled memories. The selected search provider receives search queries; the OS may use its speech recognition service.
- Keep real API keys, tokens, passwords, `.env` files, signing material, private databases, service credentials and private user documents outside Git. Use placeholders in examples and mock credentials in tests.
- Review staged changes and run secret scanning before publishing. GitHub Actions checks pushed commits and pull requests for leaked secrets. If a secret has ever been exposed, revoke or rotate it immediately.

### Credits and references

- [Sub2API](https://github.com/Wei-Shaw/sub2api) — the upstream gateway and the inspiration for the app's navy and teal visual identity. Its original logo asset is preserved in [`branding/sub2api-logo.svg`](branding/sub2api-logo.svg); the upstream project uses [LGPL-3.0](https://github.com/Wei-Shaw/sub2api/blob/main/LICENSE).
- [MWAPI portal](https://api.mwapi.dev/register?aff=4AS2TTMKGU9B) — hosted service used by the app.
- [Sub2API usage implementation](https://github.com/Wei-Shaw/sub2api/blob/main/frontend/src/views/KeyUsageView.vue), [Sub2API image generation](https://github.com/Wei-Shaw/sub2api/blob/main/backend/internal/service/openai_images.go) and [Anthropic Messages vision format](https://platform.claude.com/docs/en/build-with-claude/vision).
- App developer — [Mohammed Alloboany](https://www.linkedin.com/in/mohammed-alloboany/).

The app follows the device's light/dark appearance. To regenerate icons following a logo change, export the SVG to PNG with `rsvg-convert` for the sizes in `android/app/src/main/res/mipmap-*`, `ios/Runner/Assets.xcassets/AppIcon.appiconset`, `macos/Runner/Assets.xcassets/AppIcon.appiconset` and `assets/logo.png` (512×512). Android uses adaptive foreground and background launcher layers.

---

<div dir="rtl" lang="ar">

## العربية

**محادثات MWAPI — تطبيق ذكاء اصطناعي لمنظومة MWAPI وSub2API وبوابات API المتوافقة، مبني باستخدام Flutter لأجهزة Android وiOS وmacOS.**

استخدم مفاتيح MWAPI الموجودة لديك أو اتصل ببوابة أخرى متوافقة للدردشة مع نماذج الذكاء الاصطناعي، وتوليد الصور، والبحث في الإنترنت، والعمل على الملفات والمشاريع مباشرةً من الهاتف أو الماك. تتوفر الواجهة بثماني لغات، ويمكنك المحادثة باللغات التي يدعمها النموذج.

[English](#english) · [الحصول على مفتاح MWAPI](https://api.mwapi.dev/register?aff=4AS2TTMKGU9B) · [مشروع Sub2API](https://github.com/Wei-Shaw/sub2api) · [إصدارات التطبيق](https://github.com/malloboany/mwapi_chat/releases)

### العلاقة مع MWAPI وSub2API

مشروع [Sub2API](https://github.com/Wei-Shaw/sub2api) هو بوابة API مفتوحة المصدر تجمع الوصول إلى مزوّدي نماذج الذكاء الاصطناعي ضمن خدمة موحّدة. تدير البوابة مفاتيح API وحسابات المزوّدين وتوجيه طلبات النماذج والحصص واحتساب الاستخدام. أما [MWAPI](https://api.mwapi.dev/register?aff=4AS2TTMKGU9B) فهي خدمة البوابة المستضافة المبنية على Sub2API التي يتصل بها التطبيق.

يوفر تطبيق محادثات MWAPI واجهة مخصصة للهاتف والماك للاستفادة اليومية من هذه الخدمة. إذا كنت تستخدم MWAPI بالفعل مع أدوات البرمجة أو تطبيقات الذكاء الاصطناعي الأخرى، يمكنك استخدام مفتاحك الحالي داخل التطبيق والوصول إلى النماذج والحصة المرتبطة به. تمر طلبات المحادثة وتوليد الصور عبر البوابة نفسها ويُحتسب استخدامها بحسب حسابك أو إعدادات مفتاحك في الخدمة.

| المكوّن | دوره |
| --- | --- |
| [Sub2API](https://github.com/Wei-Shaw/sub2api) | البوابة مفتوحة المصدر والبنية البرمجية للـ API |
| [MWAPI](https://api.mwapi.dev/register?aff=4AS2TTMKGU9B) | الخدمة المستضافة التي توفر المفاتيح والوصول إلى النماذج والرصيد وبيانات الاستخدام |
| محادثات MWAPI | تطبيق Flutter للمحادثات والصور والملفات والبحث ومساحات العمل |

الاتصال الافتراضي هو MWAPI عبر `https://api.mwapi.dev/v1`. يمكنك الاتصال بخادم Sub2API الخاص بك أو بخدمة أخرى توفر API متوافقاً من خلال اختيار الخدمة الجاهزة أو كتابة عنوان Base URL مخصص. يرتبط كل مفتاح محفوظ ببوابته وبروتوكوله الخاص. راجع [`lib/gateway.dart`](lib/gateway.dart) و[`lib/mwapi.dart`](lib/mwapi.dart) لإعداد الاتصال وتوجيه الطلبات.

يُطوّر تطبيق محادثات MWAPI بشكل مستقل. يمكن الرجوع إلى [مستودع Sub2API](https://github.com/Wei-Shaw/sub2api) لتوثيق البوابة الأصلية ومشكلاتها.

### ابدأ الاستخدام

1. أنشئ حساباً عبر [رابط التسجيل في MWAPI](https://api.mwapi.dev/register?aff=4AS2TTMKGU9B)، أو سجّل الدخول إذا كان لديك حساب بالفعل.
2. احصل على مفتاح MWAPI من حسابك. يمكنك استخدام مفتاحك الحالي إذا كان يسمح بالوصول إلى النماذج التي تريدها.
3. راجع [إصدارات GitHub](https://github.com/malloboany/mwapi_chat/releases) لمعرفة النسخ المتاحة، أو [ابنِ التطبيق من الكود المصدري](#البناء-من-الكود-المصدري).
4. افتح التطبيق مع تحديد MWAPI افتراضياً، واختر اسماً واضحاً لمفتاحك، ثم ألصقه في شاشة البداية.
5. اختر **محادثة جديدة** أو **محادثة مؤقتة** من الرئيسية، ثم اختر النموذج وابدأ المحادثة. افتح الإعدادات ← الرصيد والاستخدام لمراجعتهما للمفتاح الحالي.

إذا كنت تستخدم MWAPI أو تدير خدمة Sub2API خاصة بك، [تابع المستودع وضع نجمة له](https://github.com/malloboany/mwapi_chat) لمتابعة التطوير، و[افتح Issue](https://github.com/malloboany/mwapi_chat/issues) لمشاركة اقتراحاتك أو طلب دعم التكامل أو الإبلاغ عن مشكلات التوافق. احذف بيانات الاعتماد والمعلومات الخاصة من أي بلاغ قبل نشره.

### إعدادات البوابات والخدمات المتوافقة

افتح **الإعدادات ← إعدادات البوابات** لعرض الاتصال الحالي أو التبديل بين الاتصالات المحفوظة أو إضافة بوابة ومفتاح. عند وجود مفتاح واحد، يكون هو المفتاح النشط تلقائياً. توفر شاشة البداية أيضاً إمكانية اختيار الخدمة ورابطاً لفتح بوابة MWAPI. تبقى مفاتيح النسخ السابقة مرتبطة بخدمة MWAPI تلقائياً.

| الخدمة | عنوان API الأساسي | بروتوكول المحادثة |
| --- | --- | --- |
| [MWAPI](https://api.mwapi.dev/register?aff=4AS2TTMKGU9B) (افتراضي) | `https://api.mwapi.dev/v1` | Sub2API تلقائي |
| [Sub2API مستضاف ذاتياً](https://github.com/Wei-Shaw/sub2api) | عنوان بوابتك عبر HTTPS | Sub2API تلقائي |
| [OpenRouter](https://openrouter.ai/docs/quickstart) | `https://openrouter.ai/api/v1` | OpenAI Chat Completions |
| [OpenAI](https://platform.openai.com/docs/api-reference/introduction) | `https://api.openai.com/v1` | OpenAI Chat Completions |
| [Anthropic](https://platform.claude.com/docs/en/api/overview) | `https://api.anthropic.com/v1` | Anthropic Messages |
| [DeepSeek](https://api-docs.deepseek.com/) | `https://api.deepseek.com` | OpenAI Chat Completions |
| [WandAPI](https://wandapi.ai/docs/config/general) | `https://wandapi.ai/v1` | Anthropic Messages |

لإعداد بوابة مخصصة، أدخل عنوان API الأساسي واختر Sub2API تلقائي أو OpenAI Chat Completions أو Anthropic Messages بحسب توثيق الخدمة. يُضاف `/v1` تلقائياً إلى عنوان Sub2API دون مسار، بينما تستخدم الأوضاع الأخرى المسار الأساسي كما تدخلُه. استخدم HTTPS دون بيانات اعتماد في العنوان أو معاملات استعلام أو مسار طلب كامل مثل `/chat/completions`.

تحتاج كل خدمة إلى مفتاحها الخاص. يحتفظ التطبيق بعنوان البوابة لكل مفتاح ويستخدم بيانات اعتماده معها فقط. عند متابعة محادثة محفوظة عبر بوابة أخرى، يطلب التطبيق تأكيد إرسال سياقها السابق. تختلف إتاحة النماذج والأدوات والمرفقات والبث وتوليد الصور بحسب الخدمة والنموذج، وتستند الإعدادات الجاهزة إلى توثيق الخدمات. يتاح الرصيد والاستخدام ضمن الإعدادات لاتصالات Sub2API التي توفر `/v1/usage`. واجهات الرصيد الخاصة بالخدمات وبروتوكولا OpenAI Responses وGemini الأصلي غير مدعومة حالياً.

### الميزات

| الميزة | ما يمكنك فعله |
| --- | --- |
| البوابات ومفاتيح API متعددة | اختيار خدمة متوافقة أو عنوان مخصص وإضافة المفاتيح وتسميتها وإدارتها والتبديل بينها |
| المحادثات | اختيار النموذج والبث المباشر والإيقاف وإعادة الطلب ونسخ الردود المنسّقة |
| المرفقات | إرسال الصور وملفات PDF وWord والملفات النصية المدعومة |
| توليد الصور وتعديلها | توليد صورة من برومبت وتعديل صورة مرجعية بنموذج GPT Image وعرض رسومات SVG |
| البحث في المحادثات | فلترة المحادثات حسب المشروع أو النموذج أو التاريخ وفتح الرسالة المطابقة مباشرة |
| مقارنة النماذج | طرح السؤال على نموذجين إلى أربعة وحفظ المقارنة أو المتابعة من إجابة مختارة |
| المفضلة والتصدير | تنظيم الرسائل والتقارير بالوسوم وتصدير المحادثات والمقارنات إلى Markdown أو PDF |
| الاستخدام والميزانية | عرض الاستخدام المحلي حسب المفتاح والنموذج ومتابعة التكلفة اليومية من البوابة |
| المهام المجدولة | جدولة التذكيرات والتقارير محلياً أو تشغيل التقارير عبر خدمة ذاتية الاستضافة |
| النسخ الاحتياطي والمزامنة | تصدير النسخ المشفّرة واستعادتها ودمج التغييرات المتوافقة عبر WebDAV |
| البحث في الإنترنت | البحث وقراءة صفحات الويب العامة مع إرفاق روابط المصادر |
| البحث المتعمّق | تخطيط عدة استعلامات وقراءة مصادر مستقلة وإعداد تقرير موثّق |
| استرجاع الملفات وتحليلها | استرجاع المقاطع المناسبة من المستندات وتحليل CSV وTSV وExcel وعرض المراجع المحلية |
| Code Interpreter | تنفيذ مجموعة محدودة من Python محلياً للحسابات وبيانات الجداول وعرض الكود والنتائج |
| إنشاء الملفات | إنشاء وتنزيل ملفات Word وExcel وPowerPoint وPDF وCSV والنص وMarkdown |
| الذاكرة | حفظ التفضيلات وتعديلها ونسيانها لاستخدامها عبر المحادثات |
| المشاريع | تنظيم المحادثات ضمن مشاريع لها تعليمات وملفات مشتركة |
| الصوت | إملاء الرسائل وقراءة الردود وإجراء محادثات صوتية بتبادل الأدوار |
| Advanced Artifacts | تعديل ومعاينة وتصدير HTML وSVG وMarkdown والكود وحفظ إصدارات متعددة |
| OCR | استخراج النص من الصور وصفحات PDF الممسوحة بنموذج رؤية متوافق |
| مكتبة البرومبتات | حفظ القوالب والبحث فيها وإعادة استخدامها مع متغيرات اختيارية |
| MCP | اكتشاف أدوات MCP البعيدة واستدعاؤها بعد الموافقة |
| المساعدون المخصصون | تعليمات ونموذج مفضل وإتاحة MCP قابلة لإعادة الاستخدام |
| التوجيه الذكي | اختيار نموذج مناسب وإعادة المحاولة عند أخطاء البوابة المؤهلة |
| فروع المحادثات | إنشاء فرع وتعديل الرسائل وإعادة التوليد مع الاحتفاظ بالأصل |
| Firebase (Android, iOS) | Analytics وCrashlytics وإشعارات FCM مع ملف الإعداد المحلي |
| الرصيد والاستخدام | مراجعة المحفظة والحصص والطلبات والرموز والتكاليف |
| السجل المحلي والخصوصية | العودة إلى المحادثات أو حذفها وبدء محادثات مؤقتة دون حفظ السجل أو الذاكرة |
| الشكل | ثماني لغات للواجهة، واتجاه من اليمين إلى اليسار بالعربية، ووضعان فاتح وداكن |

#### إعدادات التطبيق

اختر لغة الواجهة عند الإعداد الأول أو من **الإعدادات ← لغة التطبيق**. تتوفر الإعدادات من شريط الرئيسية أو من قائمة **المزيد** داخل المحادثة. اختر العربية أو الإنجليزية أو إحدى اللغات الست المضافة.

- تضيف المرحلة الأولى الإسبانية لأميركا اللاتينية والبرتغالية البرازيلية والفرنسية.
- تضيف المرحلة الثانية الإندونيسية والهندية والصينية المبسّطة.

يحفظ التطبيق اختيارك على هذا الجهاز ويبدّل لغة الواجهة فوراً. يكون التنقّل من اليمين إلى اليسار بالعربية. يبقى محتوى الرسائل بلغته الأصلية، وللإملاء الصوتي والقراءة إعداداتهما الخاصة. يأتي خط Tajawal مضمّناً للنص العربي واللاتيني، وتستخدم الكتابات الأخرى خطوط النظام. [ترخيص Tajawal](assets/fonts/tajawal/OFL.txt)

عدّل النص الإنكليزي المرجعي ومفاتيح الترجمة المطابقة في [ملفات ARB](lib/l10n/). حافظ على أسماء المتغيّرات نفسها في كل لغة. شغّل `flutter gen-l10n` لإعادة توليد نصوص Dart. يسجّل Flutter أي نصوص غير مترجمة في `.dart_tool/untranslated_l10n.json` ويعرضها بالإنكليزية. عند تعديل نصوص نظام التشغيل، شغّل أيضاً `dart tool/generate_platform_strings.dart` لإعادة توليد أوصاف الأذونات على أنظمة Apple وتسميات إشعارات Android من الملفات نفسها. تتبع موارد النظام لغة الجهاز.

يظهر في أسفل الإعدادات رقم النسخة المثبتة ورقم البناء ورابط المطوّر على LinkedIn.

#### المفاتيح والنماذج

- يحتاج التطبيق مفتاحاً واحداً على الأقل. يمكن إضافة مفاتيح لمجموعات MWAPI أو لخدمات متوافقة أخرى وإدارتها من زر المفتاح أعلى المحادثة، بما يشمل التبديل وإعادة التسمية والحذف. لا يمكن حذف المفتاح الأخير.
- يتذكر كل مفتاح آخر نموذج اختير معه، وتتذكر كل محادثة آخر مفتاح استُخدم فيها. تستخدم المحادثات القديمة دون مفتاح مرتبط أول مفتاح محفوظ. يُنقل المفتاح المحفوظ من النسخ السابقة تلقائياً. تعرض قائمة المفاتيح قيماً مخفية جزئياً وتحدد المفاتيح غير الصالحة لتصحيحها.
- تُجلب النماذج المتاحة للمفتاح عبر `GET /v1/models`، ويمكن إدخال معرّف نموذج يدوياً. تتحدد الميزات والنماذج المتاحة بحسب البوابة ومجموعة المفتاح.

#### المحادثات والمرفقات

- تظهر الردود بتنسيق Markdown مع العناوين والقوائم والجداول والكود والروابط القابلة للفتح، ويمكن نسخ الرد الأصلي.
- يمكن إرفاق صورة أو ملف واحد لكل رسالة. تُحفظ المرفقات ضمن المحادثة. تستطيع ردود المتابعة استخدام المرفقات الحديثة ومقاطع من الملفات الأقدم، أو إرسال صورة أو مستند PDF قديم إذا أشار إليه السؤال وكان حجمه ملائماً للطلب.
- يلخّص التطبيق الرسائل الأقدم تلقائياً في المحادثات الطويلة، ويرسل الخلاصة مع أحدث الرسائل عبر Chat Completions أو Messages. يقدّر حجم الطلب حسب حد سياق النموذج عندما توفّره البوابة. يبقى النص الأصلي كاملاً في السجل والبحث والتصدير والنسخ الاحتياطية. يحدّث التطبيق الخلاصة بطلب منفصل إلى النموذج والبوابة المحدّدين، وقد يزيد ذلك وقت الانتظار وكلفة الاستخدام. تُحفظ الخلاصة على الجهاز للمحادثات المحفوظة، وفي الذاكرة طوال الجلسة للمحادثات المؤقتة.

| نوع الملف | الحد وطريقة التعامل |
| --- | --- |
| JPEG وPNG وGIF وWebP | حتى 5 ميغابايت، وتتطلب نموذجاً يدعم الرؤية. |
| PDF | حتى 10 ميغابايت. استرجاع النص محلياً مع مراجع الصفحات على iOS وmacOS وAndroid 15 فأحدث. يُرسل المستند الأصلي على Android الأقدم وللملفات الممسوحة ضوئياً أو المقروءة جزئياً أو الأسئلة البصرية بحسب دعم النموذج. |
| Word (`.docx`) | استخراج ما يصل إلى 2 ميغابايت من النص لاسترجاع المقاطع محلياً. |
| النصوص UTF-8 وMarkdown وJSON والكود | حتى 2 ميغابايت من النص، مع إرسال الملفات الصغيرة كاملة واسترجاع مقاطع مناسبة من الملفات الكبيرة. |
| CSV وTSV وExcel (`.xlsx`) | تحليل الجداول محلياً بما يشمل أوراق Excel والنصوص المشتركة ونتائج المعادلات المحفوظة. حتى 2 ميغابايت من البيانات المستخرجة و200 ألف خلية لكل ملف جدولي أو مصنف. |

الحد العام للملفات 10 ميغابايت. صيغ `xls` و`doc` القديمة وPowerPoint والملفات المضغوطة والصوت والفيديو غير مدعومة حالياً كمرفقات.

- يحفظ التطبيق المحادثات تلقائياً في قاعدة SQLite محلية. عند تشغيل التطبيق، يظهر الشعار بحركة قصيرة. تظهر أيقونة التطبيق في وسط الشاشة الرئيسية فوق زري **محادثة جديدة** و**محادثة مؤقتة**، ويظهر **سجل المحادثات** تحتهما. يُفتح السجل في صفحة منفصلة تتيح البحث في المحادثات المحفوظة وفتحها وحذفها. تتيح القائمة الجانبية أيضاً الوصول إلى السجل والمشاريع والمساعدين المخصصين ومقارنة النماذج والمفضلة والاستخدام والمهام المجدولة. يظهر رقم الإصدار ورابط المطوّر في أسفلها. افتح **الإعدادات** لإدارة الذاكرة والمفاتيح والبوابات. يظهر محدّد النموذج في شريط المحادثة. افتح **المزيد** لإعدادات الويب ومكتبة البرومبتات والتوجيه الذكي والتصدير وإجراءات المشروع عند توفرها. اضغط اسم المشروع لإدارة تعليماته وملفاته المشتركة، أو استخدم أيقونة المحادثة أو المحادثة المؤقتة لبدء محادثة جديدة ضمنه.
- يمكن حذف محادثة من السجل، أو استخدام الإعدادات ← حذف جميع المحادثات لمسح المحادثات العامة ومحادثات المشاريع معاً. يتطلب الخياران تأكيداً، وتبقى المشاريع وملفاتها المشتركة والذكريات والمفاتيح محفوظة.
- استخدم أيقونة المحادثة المؤقتة بجانب محدّد النموذج لتبديل وضع المحادثة الجديدة مع إبقاء المسودة والمرفقات. تختفي الأيقونة عند إرسال أول رسالة. تحتفظ المحادثات المؤقتة (Incognito) بالرسائل والمرفقات والردود أثناء تشغيل التطبيق فقط. لا تقرأ الذاكرة المحفوظة أو تحدّثها، سواء في المحادثات العامة أو المشاريع. تستطيع محادثة المشروع المؤقتة استخدام تعليمات المشروع وملفاته المشتركة. تُحذف المحادثة المؤقتة عند العودة للرئيسية أو فتح محادثة أخرى أو إغلاق التطبيق. تستقبل بوابة API المختارة وأدوات الويب المفعّلة بيانات الطلب اللازمة كالمعتاد.
- تظهر الردود تدريجياً عبر SSE عند دعمه. يدعم التطبيق أيضاً الردود بصيغة JSON العادية. يمكن إيقاف الطلب أثناء الرد أو البحث والاحتفاظ بالإجابة الجزئية. في المحادثات العادية تبقى رسالتك محفوظة عند انقطاع الاتصال. ينتهي انتظار البث بعد خمس دقائق متواصلة دون أحداث من النموذج حتى لو استمرت نبضات الاتصال. يمكنك إعادة الطلب مع البث أو اختيار إعادة الطلب بدون بث للحصول على استجابة JSON عادية. قد تُحتسب كل إعادة طلب كطلب جديد. تسجل نسخ التطوير مراحل الطلب وتوقيته وعدد أحداث البث دون تسجيل محتوى المحادثة أو قيم بيانات الاعتماد.

#### توليد الصور وتعديلها ورسومات SVG

- تدعم ميزة توليد الصور معرّفات مثل `gpt-image-*` و`dall-e-*` ونماذج صور Grok عبر `POST /v1/images/generations`، بشرط أن توفر البوابة مسار توليد صور متوافقاً. في MWAPI يلزم مفتاح من مجموعة OpenAI أو Grok تتيح توليد الصور.
- اختر نموذجاً يبدأ معرّفه بـ `gpt-image-`، ثم أرفق صورة مرجعية واحدة بصيغة PNG أو JPEG أو WebP حتى 5 ميغابايت واكتب التعديل المطلوب. يمكنك استخدام صورة مولّدة بالضغط على **استخدم كصورة مرجعية**. يرسل التطبيق الطلب بصيغة multipart عبر مسار `POST /v1/images/edits` لدى البوابة المختارة. تحقّق من إتاحة النموذج ومسار التعديل لدى بوابتك. [واجهة الصور من OpenAI](https://developers.openai.com/api/reference/resources/images/methods/edit)
- تظهر الصور الناتجة في المحادثة مع أزرار الحفظ والمشاركة، وتُحفظ في سجل المحادثات العادية. تُستبدل الصورة المولّدة في سياق الطلبات اللاحقة بوصف نصي يشير إلى وجودها.
- يعرض التطبيق كود SVG الصادر في الرد كرسمة قابلة للعرض والمشاركة أو الحفظ بصيغة PNG بخلفية بيضاء، مع إمكانية فتح الكود الأصلي. قد يتطلب الحفظ إذن الصور أو التخزين بحسب النظام.

#### البحث في المحادثات ومقارنة النماذج

- افتح **البحث في المحادثات** من صفحة **سجل المحادثات**. ابحث محلياً في العناوين المحفوظة ورسائل المستخدم والمساعد، بما فيها محادثات المشاريع. يدعم البحث اختلاف حالة الأحرف الإنجليزية وبعض أشكال الحروف والتشكيل العربي. يمكن فلترة النتائج حسب المشروع أو معرّف النموذج أو تاريخ آخر تحديث للمحادثة. يظهر مقتطف لكل نتيجة حتى 100 محادثة، ويفتح التطبيق المحادثة عند الرسالة المطابقة ويُبرزها عندما تكون النتيجة من رسالة. يستثني البحث محتوى المرفقات والمحادثات المؤقتة.
- افتح **مقارنة النماذج** واختر نموذجين نصيين إلى أربعة وأدخل السؤال. يستخدم محدّد النموذج المفتاح الوحيد تلقائياً، ويعرض اختيار المفتاح والبوابة عند وجود أكثر من مفتاح. تظهر الإجابات عند اكتمال كل طلب وتترتب جنباً إلى جنب في الشاشات العريضة. تستقبل كل بوابة مختارة السؤال وقد تحتسب تكلفة طلب. احفظ المقارنة وأعد فتحها من زر السجل في شاشة المقارنة. ابدأ من إجابة مختارة لإنشاء محادثة محفوظة بالسؤال والإجابة والنموذج ومفتاحه. يمكن فتح المقارنات المستعادة وتصديرها عند تعذّر الوصول إلى المفتاح الأصلي.

#### المفضلة والتصدير والميزانية

- احفظ رسالة أو نتيجة بحث أو تقرير بزر المفضلة. افتح **المفضلة** لتصفّح العناصر وفلترتها بالوسوم. تفتح الإشارات المرتبطة بالمحادثات الرسالة أو المحادثة الأصلية، ويؤدي حذف المحادثة إلى إزالة إشاراتها.
- صدّر المحادثات والمقارنات إلى Markdown أو PDF من زر التصدير. يمكن تضمين روابط المصادر، ويجمع ZIP مستند المحادثة ومرفقاتها والملفات المولّدة. تُحزم مدخلات Word وExcel المستخرجة كنص وJSON على الترتيب. الحد الأقصى للمحتوى غير المضغوط 25 ميغابايت، ويستخدم PDF محرك النظام الحالي بحد 40 صفحة.
- افتح **لوحة الاستخدام والميزانية** لعرض العمليات المكتملة والرموز التي ترجعها البوابة حسب المفتاح والنموذج على الجهاز. يستثني السجل المحادثات المؤقتة. عندما تعرض Sub2API تكلفة يومية بالدولار، يمكنك تحديد ميزانية للمفتاح. يراجع التطبيق الميزانيات أثناء نشاطه بمعدل مرة واحدة لكل مفتاح كل خمس دقائق على الأكثر، ويعرض تنبيهاً داخل التطبيق مرة يومياً عند بلوغ الحد. قد تشمل تكلفة البوابة طلبات من خارج التطبيق.

#### المهام المجدولة

افتح **المهام المجدولة** من القائمة الجانبية. حدّد التاريخ والوقت واختر مرة واحدة أو يومياً أو أسبوعياً. لتوليد تقرير، أدخل البرومبت واختر نموذجاً نصياً. يستخدم محدّد النموذج المفتاح الوحيد تلقائياً، ويعرض اختيار المفتاح عند وجود أكثر من مفتاح. يحتفظ التطبيق بآخر تقرير ناجح وحالة آخر تشغيل. يمكنك تشغيل تقرير عند الطلب من قائمة المهمة. يمكن حفظ 12 مهمة لكل جهاز.

تعمل التقارير عندما يكون التطبيق نشطاً. عند العودة إلى التطبيق، تُشغّل كل مهمة متأخرة مرة واحدة وتُحدّث إلى الموعد التالي. فعّل تذكيرات النظام لجدولة أربعة تنبيهات مقبلة على الأكثر لكل مهمة مفعّلة على Android وiOS وmacOS. يتجدد جدول التنبيهات عند فتح التطبيق. يتحكم النظام بوقت عرضها، وقد يمسح Android التنبيهات المعلقة عند إعادة تشغيل الجهاز. تهيئة Firebase اختيارية لهذه التذكيرات المحلية.

لتشغيل التقارير أثناء إغلاق التطبيق، افتح **المهام المجدولة ← تقارير الخادم** واربط خدمتك الذاتية عبر HTTPS. مهام الخادم مستقلة عن مهام الجهاز. يحفظ الخادم البرومبتات وآخر تقرير ناجح، ويستخدم مفتاح بوابته المهيأ، وينفّذ المهام المستحقة بواسطة cron أو مؤقت النظام. يتكرر التقرير اليومي كل 24 ساعة والأسبوعي كل 168 ساعة. تتاح إشعارات اكتمال التقرير اختيارياً على Android وiOS عبر Firebase بعد تفعيلها للمهمة. راجع [إعداد خدمة التقارير](services/reports/README.md).

#### النسخ الاحتياطي المشفّر والمزامنة عبر WebDAV

- افتح **الإعدادات ← النسخ الاحتياطي والمزامنة**، وولّد مفتاح استرداد أو الصق مفتاحك وصدّر ملف `.mwbackup`. احتفظ بالمفتاح في مكان منفصل وأدخله عند الاستعادة. يشفّر التطبيق النسخة ويتحقق من سلامتها محلياً باستخدام AES-256-GCM. الحد الأقصى للبيانات المسلسلة في النسخة 32 ميغابايت.
- تشمل النسخة المحادثات المحفوظة ومرفقاتها والمشاريع والذاكرة وقوالب البرومبتات وإصدارات الـArtifacts والمفضلة والمقارنات المحفوظة. تُستثنى مفاتيح API وبيانات اعتماد MCP والمحادثات المؤقتة والمهام المجدولة والمقارنات غير المحفوظة وسجلات الاستخدام والميزانية ورموز خدمة التقارير وتفضيلات الجهاز. تحلّ النسخة محلّ البيانات المشمولة عند الاستعادة من ملف بعد التأكيد.
- للمزامنة، استخدم مفتاح الاسترداد نفسه ورابط HTTPS الكامل للملف على الجهازين، مثل `https://example.com/dav/mwapi.mwbackup`. أنشئ مجلد WebDAV أولاً. يجب أن يدعم الخادم GET وPUT المشروط وETag قوياً، ويمكن استخدام مصادقة Basic. اضغط **مزامنة الآن** على كل جهاز. ينقل التطبيق نسخاً كاملة مشفّرة ويدمج التغييرات المستقلة بعد تحديد نسخة أساس مشتركة. عند تطابق معرّفات سجلات أُنشئت على جهازين، يُعيد تعيينها مع مراجعها. يمكنه أيضاً جمع الرسائل المضافة من جهازين إلى المحادثة نفسها إذا بقيت إعداداتها الأساسية كما هي ولم توجد إصدارات Artifacts مرتبطة بموضع الرسائل. يطلب التطبيق اختيار نسخة كاملة عندما يتعذّر دمج التغييرات بأمان. يحتفظ محلياً ببصمات السجلات للدمج. يدعم استعادة نسخ v1 السابقة ويكتب نسخ v2 للبيانات الموسّعة.

#### البحث في الإنترنت والأدوات المباشرة

- يمكنك اختيار البحث التلقائي أو البحث مع كل رسالة أو البحث المتعمّق أو إيقاف الويب من قائمة **المزيد** في المحادثة. يحفظ التطبيق الإعداد على الجهاز.
- تستطيع النماذج الداعمة للأدوات استدعاء `web_search` و`web_fetch` بصيغتي Claude Messages وOpenAI Chat Completions. يسترجع التطبيق النتائج العامة ويقرأ الصفحات ويعرض روابط المصادر. عند تعذّر استدعاء الأدوات، يمكنه جلب معلومات عامة للاستفسارات المناسبة أو الروابط ضمن سياق الرد.
- يستخدم البحث DuckDuckGo HTML افتراضياً، ثم Bing RSS وDuckDuckGo Lite عند تعذّر النتائج. يمكنك إضافة مفتاح Brave Search API اختياري عبر إعدادات البحث، ويُحفظ في التخزين الآمن.
- تقرأ أداة الويب النص وHTML المتاح عبر HTTPS. قد تحتاج المواقع المعتمدة على JavaScript أو تسجيل الدخول والملفات الثنائية إلى أدوات أخرى. تشمل الحماية التحقق من الوجهات والتحويلات وتقييد المهلة وحجم البيانات وعدد الاستدعاءات.
- تُحفظ روابط المصادر واستخدام الرموز المجمّع عبر جولات استدعاء النموذج والأدوات عند توفرها.

#### البحث المتعمّق واسترجاع المستندات وتحليل الجداول

- **Deep Research.** اختر البحث المتعمّق من قائمة **المزيد** في المحادثة وأدخل موضوع البحث. يخطّط النموذج المختار لاستعلامين إلى أربعة استعلامات عامة، ويبحث التطبيق عنها ويقرأ ما يصل إلى ست صفحات عامة مختلفة، ثم يكتب النموذج تقريراً بالمصادر ونقاط الاختلاف ونواقص الأدلة. تظهر مراحل التقدّم ويمكن الإيقاف. يستخدم التخطيط والتقرير طلبين منفصلين للنموذج ويُجمع استهلاك الرموز. تتحدد النتائج بإتاحة البحث وإمكانية قراءة الصفحات.
- **استرجاع المستندات (RAG).** تُفهرس ملفات المحادثة الحالية والمشروع النشط محلياً باستخدام تطبيع الكلمات العربية والإنجليزية وترتيب المقاطع حسب الصلة. تُستخدم مقاطع محددة من الملفات النصية الكبيرة مع مراجع الملف والأسطر أو ورقة العمل أو صفحة PDF. يستطيع النموذج طلب مقاطع إضافية بأداة `search_files`، وتصل المقاطع المسترجعة تلقائياً إلى النماذج التي تفتقر إلى دعم الأدوات. تُحفظ المراجع مع الرد ويمكن توسيعها أسفله. يعتمد استخراج PDF على PDFKit في أجهزة Apple وعلى API النص في Android 15 فأحدث، حتى 300 صفحة و500 ألف محرف نصي. تستخدم المستندات الممسوحة ضوئياً والحالات التي تتطلب المستند الأصلي إمكانات PDF في النموذج المتوافق. يبقى OCR قدرة منفصلة.
- **تحليل الجداول.** ارفع ملف CSV أو TSV أو XLSX للمحادثة أو المشروع واسأل عن المجاميع والمتوسطات والعدد والتجميع والحد الأدنى والأقصى أو التصفية بقيمة دقيقة. تجري الحسابات محلياً على الصفوف بأداة `analyze_table`، وتتاح الإحصاءات التلقائية للنماذج التي تفتقر إلى دعم الأدوات. يُعامل أول صف يحتوي على بيانات كرؤوس أعمدة، وتُحسب الخلايا الفارغة وغير الرقمية بصورة مستقلة. يستخدم Excel نتائج المعادلات المحفوظة وتنسيقات التاريخ المعروفة. تعرض نتائج التجميع حتى 100 مجموعة وتشير إلى الاختصار عند حدوثه. اطلب مخططاً أو لوحة معلومات لتوليد Artifact تفاعلي اعتماداً على النتائج المحسوبة.

#### Code Interpreter وإنشاء الملفات

- **Code Interpreter.** اطلب من نموذج متوافق إجراء حسابات أو تحليل بيانات باستخدام Python. تنفذ أداة `run_code` مجموعة محدودة من صيغة Python داخل Dart isolate منفصل. تشمل الأرقام والنصوص والقوائم والفهرسة والمتغيرات واستيعاب القوائم والشروط والحلقات ودوال مختارة من الدوال الأساسية و`math` و`statistics`. يستطيع النموذج اختيار جدول CSV أو TSV أو XLSX محلي وورقة عمل عبر معرّف الملف، وتُقدّم حتى 20 ألف خلية ضمن المتغيرين `headers` و`rows` كقيم نصية. تستخدم الجداول الأكبر أداة `analyze_table`. التنفيذ معزول عن ملفات الجهاز والشبكة والنظام وتثبيت الحزم والاستيرادات غير المدعومة والدوال المعرّفة من المستخدم والمكتبات الأصلية مثل pandas. تشمل الحدود 12 ألف محرف من الكود و100 ألف خطوة وميزانية تنفيذ ثانيتين إضافة إلى وقت التحليل وبدء isolate، والحدود العددية وحدود المخرجات والقوائم والذاكرة. يظهر الكود المنفّذ والمخرجات والأخطاء أسفل الرد. يسمح زر تنفيذ الكود في كتل Python بالتشغيل اليدوي حتى مع النماذج غير الداعمة لاستدعاء الأدوات.
- **Document Generation.** اطلب ملف Word (`.docx`) أو Excel (`.xlsx`) أو PowerPoint (`.pptx`) أو PDF أو CSV أو TXT أو Markdown قابلاً للتنزيل. تنشئ أداة `create_document` الملف على الجهاز من محتوى منظم. يدعم Word الأقسام والفقرات والجداول، وExcel الخلايا ذات الأنواع وأوراق العمل المتعددة، وPowerPoint شرائح بعناوين ونقاط، ويستخدم PDF محرك النصوص الأصلي في Android وأجهزة Apple حتى 40 صفحة. لا تتضمن الملفات ماكرو أو اتصالات بمصادر خارجية أو معادلات جداول نشطة. تُكتب النصوص كنص في Excel وتُؤمّن نصوص CSV الشبيهة بالمعادلات. يمكن إنشاء أربعة ملفات لكل رد بحد 5 ميغابايت للملف و10 ميغابايت بمجموعها. يمكن للنماذج غير الداعمة للأدوات إرجاع كتلة `mwapi-document` منظمة. تظهر الملفات مع زر التنزيل والحفظ، وتُحفظ نتائج الكود والملفات مع المحادثات العادية وتُزال مع المحادثات المؤقتة إلا إذا حفظ المستخدم ملفاً صراحة. يرى النموذج اسم الملف وبياناته الوصفية ضمن نتائج الأدوات.

مثال: اطلب «احسب باستخدام Python المتوسط والانحراف المعياري للأرقام 12 و18 و25 و31 و39، ثم أنشئ ملف Excel وتقرير Word من صفحة واحدة بالنتائج». تحقق من بطاقة تنفيذ الكود ونزّل الملفين.

#### المساعدون والتوجيه وMCP والفروع

- افتح **الإعدادات ← المساعدون والتوجيه وMCP** لإنشاء مساعدين بأسماء وتعليمات قابلة لإعادة الاستخدام ونموذج مفضل اختياري من قائمة المفتاح الحالي وخيار إتاحة MCP. ابدأ محادثة مع المساعد من القائمة الجانبية؛ تُحفظ تعليماته مع المحادثة.
- أضف خادم MCP بعيداً بعنوان HTTPS يدعم Streamable HTTP ورمز Bearer اختياري. يتفاوض التطبيق مع إصدارات المصافحة 2025-11-25 و2025-06-18 و2025-03-26، ويكتشف الأدوات ويعالج ردود JSON وSSE. يعرض اختبار الاتصال الأدوات المكتشفة. تتاح حتى أربعة خوادم مفعلة و40 أداة لكل رد ضمن حدود لحجم الرد. يطلب التطبيق موافقتك ويعرض الوجهة والوسائط قبل تنفيذ استدعاء MCP بواسطة النموذج. تُعامل نتائج الخادم كبيانات، وتُرفض التحويلات، وتُحفظ رموز Bearer في التخزين الآمن للنظام. يبقى MCP معطلاً في المحادثات المؤقتة.
- فعّل التوجيه الذكي لترتيب نماذج المفتاح الحالي وفق مؤشرات الرؤية وملفات PDF والاستدلال. يُجرّب حتى ثلاثة نماذج عند أخطاء الحصص أو الخدمة المؤهلة، قبل بدء الرد أو تنفيذ أي أداة فقط. يبقى نموذج المساعد المفضل المحدد ثابتاً، ولا يبدّل التطبيق المفتاح أو البوابة تلقائياً.
- استخدم إنشاء فرع هنا أو تعديل الرسالة في فرع جديد أو إعادة توليد الرد في فرع جديد من فقاعات المحادثات المحفوظة. أكّد **إنشاء فرع هنا** للمتابعة من الرسالة المختارة في محادثة منفصلة، أو أكّد **إعادة توليد الرد في فرع جديد** لطلب إجابة جديدة في فرع يبدأ قبل الرد الأصلي. ينسخ الفرع محلياً الجزء المحدد والمشروع وتعليمات المساعد والمرفقات والملفات المنشأة وإصدارات الـArtifacts ذات الصلة بمعاملة واحدة. تبقى المحادثة الأصلية في السجل. تتاح الفروع للمحادثات المحفوظة.

#### Firebase على Android وiOS

- سجّل معرّف تطبيق Android `dev.mwapi.client.mwapi_chat` في Firebase وضع ملف الإعداد المنزّل في `android/app/google-services.json`، وهو مستثنى من Git. تُطبّق إضافتا Google Services وCrashlytics عند وجود الملف، ويحدد Firebase BoM مكتبات Analytics وCrashlytics وCloud Messaging المتوافقة. يمكن بناء التطبيق وتشغيله دون ملف الإعداد.
- فعّل Google Analytics للمشروع من لوحة Firebase واستعرض تقارير Crashlytics. يظهر خيار إذن الإشعارات ضمن الإعدادات الأساسية لأجهزة iOS المهيأة وAndroid 13 فأحدث؛ اضغطه لمنح الإذن أو فتح إعدادات النظام إذا كانت الإشعارات معطّلة. يطلب Android 13 فأحدث إذن الإشعارات عند أول تشغيل مهيأ. تتطلب خدمة Cloud Messaging جهازاً متوافقاً مع خدمات Google Play. يمكن عرض رسائل الإشعار ورسائل البيانات المحتوية على عنوان ونص عبر قناة إشعارات التطبيق.
- تستخدم Analytics أحداث التطبيق المحددة ومؤشرات SDK التلقائية. تُتخطى أحداث المحادثة المخصصة في الوضع المؤقت. يرسل الإبلاغ عن أخطاء Dart فئة الخطأ وأسماء الدوال فقط؛ تُستثنى نصوص المحادثة والبرومبتات ومفاتيح API ورموز الخوادم وFCM من القياس الذي ينشئه التطبيق. كما يبلّغ SDK الخاص بـCrashlytics عن الأعطال الأصلية على Android وiOS. يبقى macOS قابلاً للتشغيل دون تهيئة Firebase.

- **iPhone وiPad.** سجّل معرّف الحزمة `dev.mwapi.client.mwapiChat` في Firebase ونزّل `ios/Runner/GoogleService-Info.plist` المستثنى من Git. يحلّ Xcode مكتبات Firebase 12.19.2 باستخدام Swift Package Manager ويدمج ملف plist المحلي عند توفره، ويربط Firebase Core وAnalytics Core دون دعم معرّفات الإعلانات وCrashlytics وMessaging. تتم تهيئة Firebase عند تطابق الملف مع معرّف الحزمة. يتاح إذن الإشعارات مباشرةً من الإعدادات الأساسية. يفعّل المشروع خاصية Push Notifications والإشعارات البعيدة في الخلفية. لبناء التطبيق الموقّع على جهاز، فعّل Push Notifications لمعرّف التطبيق في Apple Developer وارفع مفتاح مصادقة APNs من إعدادات مشروع Firebase ← Cloud Messaging. تحقّق من تكامل Google Analytics من إعدادات المشروع ← Integrations؛ يفعّل التطبيق جمع البيانات ضمن SDK ويتطلب عرض التقارير ربط المشروع بخدمة Analytics. ترفع مرحلة بناء Crashlytics ملفات dSYM لنسخ الأجهزة المهيأة.

#### الذاكرة والمشاريع والصوت والـ Artifacts

- **الذاكرة.** فعّلها أو عطّلها من **الإعدادات ← الذاكرة**، وأضف المعلومات أو عدّلها أو انسها. يمكن للنماذج الداعمة للأدوات تحديث الذاكرة بطلبك. تُحفظ المعلومات في قاعدة بيانات التطبيق المحلية وتُرسل ضمن سياق المحادثات العادية عند تفعيلها. تبقى الإدارة اليدوية متاحة للنماذج التي لا تدعم أدوات الذاكرة.
- **المشاريع.** أنشئ مشروعاً باسم وتعليمات مشتركة وما يصل إلى ثمانية ملفات مرجعية بمجموع 15 ميغابايت. ابدأ أو انقل المحادثات إلى المشروع للاستفادة من المراجع. حذف المشروع يزيل تعليماته ومراجعه ويعيد محادثاته إلى القائمة العامة.
- **الصوت.** استخدم زر الميكروفون لإملاء الرسالة وتحريرها قبل إرسالها. تفتح سماعة الرأس شاشة محادثة صوتية كاملة. اضغط الميكروفون الكبير للبدء، وتابع حالة الاستماع والانتظار والرد عبر الموجة المتحركة. يوقف زر العودة الجلسة الصوتية ويعيدك إلى المحادثة حيث يظهر نص الأسئلة والردود. يحفظ التطبيق الأدوار الصوتية العادية في سجل المحادثة، ويحتفظ بالمحادثات الصوتية المؤقتة أثناء تشغيل التطبيق فقط. من الإعدادات ← الصوت والنطق اختر العربية أو الإنجليزية للإملاء، والتحديد التلقائي أو العربية أو الإنجليزية لقراءة الردود. تُحفظ هذه التفضيلات على الجهاز. تتحدد الإتاحة بخدمات النظام واللغات المثبتة وإذن الميكروفون. على Android، تظهر ضمن الإعدادات ← الصوت والنطق اختصارات دائمة إلى إعدادات النطق وتثبيت بيانات الصوت و[محرك Google على متجر Google Play](https://play.google.com/store/apps/details?id=com.google.android.tts). تتوفر الخيارات نفسها من **إعداد الصوت وتحميل اللغة** عند تعذّر القراءة. على أجهزة Apple تُدار أصوات النظام من إعدادات تسهيلات الاستخدام والصوت. على Samsung يمكنك أيضاً الانتقال إلى الإعدادات ← الإدارة العامة ← تحويل النص إلى كلام ← إعدادات المحرك المفضل ← تثبيت بيانات الصوت. اختر العربية ثم عد إلى التطبيق واضغط أيقونة قراءة الرد مجدداً.
- **Artifacts.** افتح صفحات HTML التفاعلية ومستندات Markdown من البطاقات، أو افتح Artifact من الكود. تتيح الشاشة معاينة HTML وSVG وMarkdown وعرض الكود ونسخه وحفظ الملفات. تعمل معاينة HTML في WebView معزول مع JavaScript محلي وقيود على طلبات الشبكة والتنقل والملفات. يُحفظ المحتوى مع المحادثات العادية. عدّل الكود مباشرة واحفظ إصداراً جديداً أو تنقّل بين الإصدارات واستعد إصداراً سابقاً كإصدار جديد. تبقى إصدارات المحادثة المؤقتة في الذاكرة حتى إغلاقها.
- **الصوت المباشر.** في الشاشة الصوتية تُقرأ الجمل المكتملة عند وصول النص المتدفق، أو بعد اكتمال الرد للنماذج غير المتدفقة. اضغط مقاطعة والحديث لإيقاف القراءة وإلغاء الرد الجاري وبدء دور صوتي جديد. يعتمد الإدخال والإخراج الصوتي على خدمات النظام ويتبادلان الأدوار لتجنب صدى الميكروفون.
- **OCR.** أرفق صورة أو PDF واضغط **استخراج النص (OCR)** في البنر فوق مربع الرسالة، أو اطلب استخراج النص في الرسالة. تُستخرج طبقة النص القابلة للقراءة محلياً عندما يدعمها النظام. تُحوّل صفحات PDF الممسوحة إلى صور (أول ست صفحات، حتى 10 ميغابايت) وتُقرأ بنموذج الرؤية المحدد عبر بوابتك، ويستخدم OCR للصور النموذج نفسه. قد يستهلك OCR طلبات API إضافية. يُطلب من النموذج المحدد الحفاظ على أجزاء الكلمات المقروءة وتمييز المواضع غير المقروءة بعلامة `[…]`. افتح **النص المستخرج** لمعاينة الناتج أو نسخه. اختر **استخدام** لإضافته إلى حقل الكتابة بعد أي نص موجود في المسودة. تبقى الرسالة في حقل الكتابة للمراجعة.
- **مكتبة البرومبتات.** افتح زر الإشارات المرجعية في المحادثة أو المكتبة من الإعدادات. أنشئ القوالب وعدّلها وابحث فيها واحذفها. اضغط قالباً من المحادثة لإدراجه في المسودة بعد تعبئة متغيراته مثل `{{topic}}`. تُحفظ القوالب محلياً وبشكل مستقل عن سجل المحادثات.

#### الرصيد والاستخدام

في اتصالات Sub2API، يستعلم خيار الإعدادات ← الرصيد والاستخدام من `GET /v1/usage` باستخدام المفتاح المحدد. يعرض الرصيد أو الحصة المتبقية وحدود الإنفاق وتاريخ الصلاحية وطلبات اليوم والإجمالي والرموز والتكاليف بحسب الحقول التي ترسلها البوابة. تظهر أعداد الرموز في سطرين صغيرين تحت الرد إذا أعادها النموذج. يشير السهم الصاعد إلى الإدخال، والنازل إلى الإخراج.

### التكامل البرمجي مع البوابة

| المسار | الوظيفة |
| --- | --- |
| `GET /v1/models` | عرض النماذج المتاحة للمفتاح |
| `POST /v1/messages` | محادثات ومرفقات وبث وأدوات متوافقة مع Claude |
| `POST /v1/chat/completions` | محادثات ومرفقات وبث وأدوات متوافقة مع OpenAI |
| `POST /v1/images/generations` | توليد الصور عبر النماذج المدعومة |
| `POST /v1/images/edits` | تعديل صورة مرجعية واحدة بنموذج GPT Image وبوابة متوافقة |
| `GET /v1/usage` | الاستعلام عن الرصيد والحصص والاستخدام |

في وضع Sub2API التلقائي، يبدأ التطبيق بصيغة Messages، ويتحول إلى Chat Completions عندما ترفض البوابة صراحةً مسار Messages لمجموعة النموذج، ويتذكر المسار المستخدم طوال تشغيل عميل الاتصال. يستخدم وضع OpenAI مسار Chat Completions مع مصادقة Bearer، ويستخدم وضع Anthropic مسار Messages مع `x-api-key`. تتحدد عناوين الطلبات بحسب Base URL الخاص بكل خدمة. تمر الردود وسياق المحادثة والمرفقات ونتائج الأدوات عبر البوابة. تتحكم الخدمة بتوجيه الطلبات والوصول إلى النماذج واحتساب الاستخدام.

### البناء من الكود المصدري

يتطلب المشروع Flutter 3.50.1 وDart 3.14 أو إصداراً متوافقاً، مع إعداد أدوات بناء النظام المطلوب (Android أو iOS أو macOS).

<div dir="ltr">

```sh
git clone https://github.com/malloboany/mwapi_chat.git
cd mwapi_chat
flutter pub get
flutter run
```

</div>

للتشغيل على macOS:

<div dir="ltr">

```sh
flutter run -d macos
```

</div>

لبناء Android:

<div dir="ltr">

```sh
flutter build apk --release
```

</div>

تخرج نسخة APK في `build/app/outputs/flutter-apk/app-release.apk` وتشمل معماريات arm64-v8a وarmeabi-v7a وx86_64.

- يقرأ توقيع الإصدار من `android/key.properties`، بما يشمل `storeFile` و`keyAlias` وكلمات مرور التوقيع. يجب حفظ الملف ومفتاح التوقيع خارج Git. عند غياب إعداد التوقيع تُبنى النسخة بمفتاح التطوير.
- احتفظ بنسخة احتياطية خاصة لمفتاح الإصدار وكلمات مروره. تتطلب تحديثات Android المفتاح نفسه. الانتقال من نسخة موقّعة بمفتاح التطوير إلى نسخة الإصدار يتطلب حذف التطبيق المثبّت، ما يحذف بياناته المحلية.
- فحص Lint معطّل في [`android/app/build.gradle.kts`](android/app/build.gradle.kts) لأن Lint في Android Gradle Plugin 9.3 يتعطل مع JDK 17.

لبناء إصدار iOS من Xcode، استخدم مخطط البناء المشترك **Runner release** أو نفّذ Archive من **Runner**. يشغّل كلا المخططين تهيئة إطار Flutter قبل ترجمة إضافات Swift Package. عند إنشاء مخطط جديد احتفظ بإجراء البناء المسبق **Run Prepare Flutter Framework Script**.

لتشغيل الاختبارات المحلية:

<div dir="ltr">

```sh
flutter test
```

</div>

تستخدم الاختبارات ردوداً محلية تجريبية. لتجربة الخدمة الفعلية بحسابك، أدخل مفتاحك داخل التطبيق وافتح الإعدادات ← الرصيد والاستخدام وأرسل رسالة باستخدام نموذج مدعوم.

### الخصوصية وأمان المستودع

- تُحفظ مفاتيح API التي يدخلها المستخدم في التخزين الآمن للنظام (Apple Keychain أو التخزين المحمي بمفاتيح Android Keystore). تتصل طلبات البوابات عبر HTTPS وبالمفتاح المرتبط بكل اتصال فقط. لا تُرسل مفاتيح البوابات في طلبات محركات البحث أو تنزيل الصور من المضيفات الخارجية، ولا تتبع طلبات النماذج والاستخدام الموثقة تحويلات البوابة، ويُعاد التحقق من عنوان تنزيل الصور بعد كل تحويل.
- تُحفظ المحادثات والمرفقات وملفات المشاريع والذاكرة محلياً في SQLite، وقد تحتوي على معلومات خاصة. تشمل طلبات النموذج بيانات المحادثة والمشروع والذاكرة عند تفعيلها. تصل كلمات البحث إلى مزوّد البحث المحدد، وقد يستخدم النظام خدمة التعرف على الكلام الخاصة به.
- احتفظ بمفاتيح API الحقيقية والرموز وكلمات المرور وملفات `.env` وملفات التوقيع وقواعد البيانات الخاصة وبيانات اعتماد الخدمات ومستندات المستخدمين خارج Git. استخدم قيماً وهمية في الأمثلة والاختبارات.
- راجع التغييرات المجهزة للرفع وافحصها بحثاً عن الأسرار قبل النشر. تعمل GitHub Actions على فحص التعديلات المرفوعة وطلبات الدمج. عند انكشاف أي مفتاح يجب إلغاؤه أو استبداله فوراً.

### المصادر والشكر

- [Sub2API](https://github.com/Wei-Shaw/sub2api) — البوابة الأصلية ومصدر الهوية البصرية الكحلية والتركواز للتطبيق. الشعار الأصلي محفوظ في [`branding/sub2api-logo.svg`](branding/sub2api-logo.svg)، والمشروع الأصلي مرخّص بـ [LGPL-3.0](https://github.com/Wei-Shaw/sub2api/blob/main/LICENSE).
- [بوابة MWAPI](https://api.mwapi.dev/register?aff=4AS2TTMKGU9B) — الخدمة المستضافة التي يستخدمها التطبيق.
- [آلية الاستخدام في Sub2API](https://github.com/Wei-Shaw/sub2api/blob/main/frontend/src/views/KeyUsageView.vue) و[توليد الصور في Sub2API](https://github.com/Wei-Shaw/sub2api/blob/main/backend/internal/service/openai_images.go) و[تنسيق الصور في Anthropic Messages](https://platform.claude.com/docs/en/build-with-claude/vision).
- مطوّر التطبيق — [m.alloboany](https://www.linkedin.com/in/mohammed-alloboany/).

يتبع التطبيق المظهر الفاتح والداكن للجهاز. لإعادة توليد الأيقونات عند تعديل الشعار، صدّر SVG إلى PNG باستخدام `rsvg-convert` بالمقاسات الموجودة في `android/app/src/main/res/mipmap-*` و`ios/Runner/Assets.xcassets/AppIcon.appiconset` و`macos/Runner/Assets.xcassets/AppIcon.appiconset` و`assets/logo.png` بدقة 512×512. يستخدم Android طبقتي الخلفية والرمز للأيقونة المتكيّفة.

</div>
