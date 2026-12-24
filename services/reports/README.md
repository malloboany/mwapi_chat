# Self-hosted report worker

[English](#english) · [العربية](#العربية)

## English

Run scheduled model prompts when the MWAPI Chat app is closed. The worker is a single-owner service. A bearer token gives access to all its schedules and reports. Use a separate instance and private SQLite file for each owner. Keep the WSGI listener on loopback behind an HTTPS reverse proxy. The proxy must forward the Authorization header, cap request bodies at 64 KiB, and pass paths and methods through. All outgoing model requests go to the operator-configured HTTPS origin with redirects disabled.

### Set up

1. Use Python 3.10 or later, create a virtual environment, and install `gunicorn`. Create a private directory for SQLite.
2. Set these variables in your private process environment. Use the same values for the WSGI process and the periodic worker.

| Variable | Value |
| --- | --- |
| `MWAPI_REPORT_TOKEN` | A unique random token of at least 32 printable ASCII characters. Generate one with `python -c 'import secrets; print(secrets.token_urlsafe(32))'` |
| `MWAPI_REPORT_GATEWAY_URL` | Full HTTPS API base, such as `https://api.mwapi.dev/v1` |
| `MWAPI_REPORT_GATEWAY_KEY` | A dedicated gateway key with access to the allowed models |
| `MWAPI_REPORT_MODELS` | Comma-separated allowed model IDs |
| `MWAPI_REPORT_PROTOCOL` | `openai` for Chat Completions, or `anthropic` for Messages |
| `MWAPI_REPORT_DB` | Absolute path to a private server SQLite file |

3. Run the API under a service manager from this directory with `gunicorn --bind 127.0.0.1:8787 'report_worker:create_app()'`. Publish the local listener through an HTTPS proxy and rate-limit access there.
4. Run `python /absolute/path/to/report_worker.py tick` once per minute using cron or a system timer with the same private environment. Each tick claims up to four due jobs. A crash after claiming a job records an interruption and advances the schedule to avoid automatically repeating a potentially billed request.
5. In the app, open **Scheduled tasks → Server reports → Configure report service** and enter the HTTPS base URL and your service token. Choose an allowed model and create a server report.

The server stores prompts and report text in its private SQLite file. The mobile API key remains on the device. The worker uses the gateway key from its own environment and retains the latest successful report and last run status. Server intervals are 24 hours and 168 hours. Time-zone and daylight-saving changes affect local display times. Keep the service host running for reports to run while the app is closed.

### Optional Firebase push

For Android or iOS builds with Firebase configured, install `google-auth` and `requests` in the worker environment. Set `MWAPI_REPORT_FIREBASE_PROJECT` to the app’s Firebase project ID and configure Google Application Default Credentials with permission to send FCM messages. Keep any service-account file outside the repository. Turn on **Notify when the report finishes** on the device when saving the job. The app sends the device registration token to your worker. The notification contains a generic status. Re-save the job on the desired device if the token changes. [Firebase HTTP v1 documentation](https://firebase.google.com/docs/cloud-messaging/send/v1-api)

Run the local service checks with `python -m unittest -v` from this directory.

## العربية

تشغّل هذه الخدمة برومبتات التقارير المجدولة عند إغلاق تطبيق MWAPI Chat. الخدمة لمستخدم واحد. يتيح رمز Bearer الوصول إلى كل مهامها وتقاريرها. خصّص نسخة خدمة وملف SQLite خاصاً لكل مستخدم. شغّل WSGI على عنوان loopback خلف وكيل HTTPS يمرّر ترويسة Authorization والمسارات والطرق ويحدّ أحجام الطلبات عند 64 كيلوبايت. يتصل العامل ببوابة HTTPS التي يحددها المشغّل ويرفض تحويل الطلب إلى عنوان آخر.

### الإعداد

1. استخدم Python 3.10 أو أحدث وأنشئ بيئة افتراضية وثبّت `gunicorn` وأنشئ مجلداً خاصاً لملف SQLite.
2. اضبط المتغيرات التالية في بيئة العمليات الخاصة. استخدم القيم نفسها لخادم WSGI والعامل الدوري.

| المتغير | القيمة |
| --- | --- |
| `MWAPI_REPORT_TOKEN` | رمز عشوائي فريد من 32 حرف ASCII قابلاً للطباعة على الأقل. يمكنك توليده بالأمر `python -c 'import secrets; print(secrets.token_urlsafe(32))'` |
| `MWAPI_REPORT_GATEWAY_URL` | عنوان HTTPS الأساسي الكامل مثل `https://api.mwapi.dev/v1` |
| `MWAPI_REPORT_GATEWAY_KEY` | مفتاح بوابة مخصص يتيح النماذج المعتمدة |
| `MWAPI_REPORT_MODELS` | معرّفات النماذج المسموحة مفصولة بفواصل |
| `MWAPI_REPORT_PROTOCOL` | القيمة `openai` لواجهة Chat Completions أو `anthropic` لواجهة Messages |
| `MWAPI_REPORT_DB` | مسار مطلق لملف SQLite خاص على الخادم |

3. شغّل API كخدمة من هذا المجلد بالأمر `gunicorn --bind 127.0.0.1:8787 'report_worker:create_app()'`، وأتح عنوان الاستماع المحلي عبر وكيل HTTPS يضبط معدل الوصول.
4. شغّل `python /absolute/path/to/report_worker.py tick` مرة كل دقيقة عبر cron أو مؤقت نظام بنفس البيئة الخاصة. يحجز كل تشغيل أربعة تقارير مستحقة على الأكثر. عند توقف العامل بعد حجز مهمة، تُعلّم كمهمة منقطعة ويتقدم موعدها لتجنّب إعادة طلب يحتمل أن يكون مدفوعاً.
5. افتح **المهام المجدولة ← تقارير الخادم ← إعداد خدمة التقارير** داخل التطبيق، وأدخل عنوان HTTPS ورمز الخدمة. اختر نموذجاً مسموحاً وأنشئ تقريراً.

يحفظ الخادم البرومبتات ونصوص التقارير في ملف SQLite الخاص به. يبقى مفتاح التطبيق على الجهاز، ويستخدم العامل مفتاح البوابة من بيئته الخاصة. تحتفظ الخدمة بآخر تقرير ناجح وحالة آخر تشغيل. التكرار كل 24 أو 168 ساعة ويُعرض الوقت في التطبيق بحسب المنطقة الزمنية للجهاز. يلزم استمرار تشغيل الخادم لإعداد التقارير والتطبيق مغلق.

### إشعارات Firebase الاختيارية

في نسخ Android أو iOS المهيأة لـFirebase، ثبّت `google-auth` و`requests` في بيئة العامل. اضبط `MWAPI_REPORT_FIREBASE_PROJECT` على معرّف مشروع Firebase الخاص بالتطبيق، وهيّئ بيانات اعتماد Google الافتراضية بإذن إرسال رسائل FCM. احتفظ بملف حساب الخدمة خارج المستودع. فعّل **إشعار عند اكتمال التقرير** عند حفظ المهمة من الجهاز المطلوب. يرسل التطبيق رمز تسجيل الجهاز إلى عاملك، ويحمل الإشعار حالة عامة. أعد حفظ المهمة من الجهاز المطلوب إذا تغيّر الرمز. [دليل Firebase HTTP v1](https://firebase.google.com/docs/cloud-messaging/send/v1-api)

شغّل اختبارات الخدمة محلياً من هذا المجلد بالأمر `python -m unittest -v`.
