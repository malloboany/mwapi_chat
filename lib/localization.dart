import 'package:flutter/widgets.dart';

import 'preferences.dart';

extension LocalizedContext on BuildContext {
  String tr(String text) => translate(text, preferences.language);
}

/// UI labels and application-owned messages. User content and model responses
/// are kept in their original language.
String translate(String text, String language) {
  if (language != 'en') return text;
  return text.split('\n').map(_translateLine).join('\n');
}

String _translateLine(String text) {
  final exact = _english[text];
  if (exact != null) return exact;
  for (final (pattern, replacement) in _templates) {
    final match = pattern.firstMatch(text);
    if (match != null) return replacement(match);
  }
  return text;
}

final _templates = <(RegExp, String Function(RegExpMatch))>[
  (RegExp(r'^النموذج المستخدم: (.+)$'), (m) => 'Model used: ${m[1]}'),
  (
    RegExp(r'^جارٍ استخراج النص من الصفحة (\d+)…$'),
    (m) => 'Extracting text from page ${m[1]}…',
  ),

  (RegExp(r'^مفتاح (\d+)$'), (m) => 'Key ${m[1]}'),
  (RegExp(r'^محادثة مؤقتة في (.+)$'), (m) => 'Temporary chat in ${m[1]}'),
  (RegExp(r'^محادثة جديدة في (.+)$'), (m) => 'New chat in ${m[1]}'),
  (RegExp(r'^محادثة مؤقتة · (.+)$'), (m) => 'Temporary chat · ${m[1]}'),
  (RegExp(r'^حذف «(.+)»؟$'), (m) => 'Delete “${m[1]}”?'),
  (RegExp(r'^حذف (.+)$'), (m) => 'Delete ${m[1]}'),
  (
    RegExp(r'^سيتم حذف «(.+)» ومرفقاتها والردود المحفوظة نهائياً من السجل\.$'),
    (m) =>
        '“${m[1]}” and its attachments and saved replies will be permanently removed from history.',
  ),
  (
    RegExp(r'^هذا المفتاح مضاف باسم «(.+)»\.$'),
    (m) => 'This key is already saved as “${m[1]}”.',
  ),
  (
    RegExp(r'^سيُرسل سياق المحادثة الحالي إلى (.+)\.$'),
    (m) => 'The current conversation context will be sent to ${m[1]}.',
  ),
  (RegExp(r'^الخدمة: (.+)$'), (m) => 'Service: ${m[1]}'),
  (RegExp(r'^الرصيد والاستخدام · (.+)$'), (m) => 'Balance and usage · ${m[1]}'),
  (RegExp(r'^مراجع الملفات \((\d+)\)$'), (m) => 'File references (${m[1]})'),
  (
    RegExp(r'^رموز الإدخال (.+)  ·  الإخراج (.+)$'),
    (m) => 'Input tokens ${m[1]}  ·  Output ${m[2]}',
  ),
  (RegExp(r'^معاينة · (.+)$'), (m) => 'Preview · ${m[1]}'),
  (RegExp(r'^كود (.+)$'), (m) => '${m[1]} code'),
  (RegExp(r'^(.+) بايت$'), (m) => '${m[1]} bytes'),
  (RegExp(r'^(.+) كيلوبايت$'), (m) => '${m[1]} KB'),
  (RegExp(r'^(.+) ميغابايت$'), (m) => '${m[1]} MB'),
  (
    RegExp(r'^جارٍ البحث المتعمّق عن (\d+) محاور…$'),
    (m) => 'Researching ${m[1]} topics…',
  ),
  (
    RegExp(r'^جارٍ قراءة المصادر (.+) من (\d+)…$'),
    (m) => 'Reading sources ${m[1]} of ${m[2]}…',
  ),
  (
    RegExp(r'^جارٍ إعداد التقرير من (\d+) صفحات مقروءة…$'),
    (m) => 'Writing report from ${m[1]} reviewed pages…',
  ),
  (
    RegExp(r'^تم استخدام (\d+) مراجع من الملفات المحلية\.$'),
    (m) => 'Used ${m[1]} references from local files.',
  ),
  (
    RegExp(
      r'^بحث متعمّق: (\d+) محاور، (\d+) صفحات مقروءة(?:، (\d+) عمليات تعذّرت)?\.$',
    ),
    (m) =>
        'Deep research: ${m[1]} topics, ${m[2]} pages reviewed${m[3] == null ? '' : ', ${m[3]} operations failed'}.',
  ),
  (
    RegExp(r'^تعذّر تنزيل الصورة من الخدمة \(HTTP (\d+)\)\.$'),
    (m) => 'Could not download the image (HTTP ${m[1]}).',
  ),
  (RegExp(r'^ملف: (.+)$'), (m) => 'File: ${m[1]}'),
];

const _english = <String, String>{
  'تم تسجيل الجهاز للإشعارات.': 'Device registered for notifications.',
  'تعذّر تسجيل APNs. تحقق من إعدادات التوقيع والإشعارات.':
      'APNs registration failed. Check signing and notification settings.',
  'بانتظار تسجيل الجهاز لدى APNs…': 'Waiting for APNs device registration…',

  'المساعدون والتوجيه وMCP': 'Assistants, routing and MCP',
  'المساعدون المخصصون': 'Custom assistants',
  'مساعد جديد': 'New assistant',
  'تعديل المساعد': 'Edit assistant',
  'اسم المساعد': 'Assistant name',
  'تعليمات المساعد': 'Assistant instructions',
  'النموذج المفضل': 'Preferred model',
  'النموذج الحالي': 'Current model',
  'خادم MCP جديد': 'New MCP server',
  'تعديل خادم MCP': 'Edit MCP server',
  'اسم الخادم': 'Server name',
  'Bearer token (اختياري)': 'Bearer token (optional)',
  'أدخل اسماً ورابط HTTPS صالحاً.': 'Enter a valid name and HTTPS URL.',
  'أدوات MCP المتاحة': 'Available MCP tools',
  'لا توجد أدوات.': 'No tools available.',
  'تعذّر الاتصال بخادم MCP.': 'Could not connect to MCP server.',
  'التوجيه الذكي للنماذج': 'Smart model routing',
  'اختيار نموذج مناسب وإعادة المحاولة عند تعذّر الخدمة ضمن المفتاح الحالي.': 'Select a suitable model and retry service failures using the current key.',
  'خوادم MCP': 'MCP servers',
  'يتم طلب موافقتك قبل إرسال أي استدعاء أداة إلى خادم MCP.':
      'You approve each tool call before it is sent to an MCP server.',
  'اختبار الاتصال': 'Test connection',
  'تعذّر إنشاء فرع المحادثة.': 'Could not create conversation branch.',
  'المحادثة غير متاحة.': 'Conversation unavailable.',
  'السماح باستدعاء أداة MCP؟': 'Allow MCP tool call?',
  'ستُرسل البيانات التالية إلى الخادم وقد تنفذ الأداة إجراءً خارج التطبيق.': 'The following data will be sent to the server and the tool may perform an external action.',
  'سماح': 'Allow',
  'جارٍ اكتشاف أدوات MCP…': 'Discovering MCP tools…',
  'جارٍ استدعاء أداة MCP…': 'Calling MCP tool…',
  'تعذّر الاتصال ببعض خوادم MCP.': 'Some MCP servers could not be reached.',
  'جارٍ التبديل إلى نموذج بديل…': 'Switching to an alternative model…',
  'تعذّر تحديد نموذج مناسب.': 'Could not select a suitable model.',
  'إنشاء فرع هنا': 'Branch from here',
  'تعديل الرسالة في فرع جديد': 'Edit message in new branch',
  'إعادة توليد الرد في فرع جديد': 'Regenerate reply in new branch',
  'توجيه ذكي': 'Smart routing',
  'Firebase والإشعارات': 'Firebase and notifications',
  'Firebase متصل بالتطبيق': 'Firebase configured',
  'Firebase غير مهيأ على هذا الجهاز':
      'Firebase is not configured on this device',
  'إرسال أحداث استخدام التطبيق فقط': 'App usage events only',
  'تقارير الأخطاء بدون محتوى المحادثات':
      'Error reports without conversation content',
  'إذن الإشعارات': 'Notification permission',
  'مفعّل': 'Enabled',
  'غير مفعّل': 'Disabled',
  'نسخ رمز FCM': 'Copy FCM token',
  'تعذّر الحصول على رمز FCM.': 'Could not obtain FCM token.',
  'اختبار إشعار محلي': 'Test local notification',
  'تم إرسال الإشعار.': 'Notification sent.',
  'فعّل إذن الإشعارات أولاً.': 'Enable notification permission first.',
  'اختبار Analytics وCrashlytics': 'Test Analytics and Crashlytics',
  'تم تسجيل حدث وخطأ تجريبي.': 'Test event and non-fatal error recorded.',
  'تعذّر تسجيل اختبار Firebase.': 'Could not record the Firebase test.',

  'مكتبة البرومبتات': 'Prompt library',
  'النص المستخرج': 'Extracted text',
  'قالب جديد': 'New template',
  'تعديل القالب': 'Edit template',
  'عنوان القالب': 'Template title',
  'نص القالب': 'Template text',
  'حذف القالب؟': 'Delete template?',
  'تعبئة متغيرات القالب': 'Fill template variables',
  'إدراج': 'Insert',
  'بحث في القوالب': 'Search templates',
  'لا توجد قوالب.': 'No templates.',
  'تعذّر حفظ أو تحميل القوالب.': 'Could not save or load templates.',
  'عنوان أو نص القالب غير صالح.': 'Invalid template title or text.',
  'تم حذف القالب.': 'The template was deleted.',
  'تعديل Artifact': 'Edit Artifact',
  'الإصدار': 'Version',
  'حفظ إصدار': 'Save version',
  'استعادة الإصدار': 'Restore version',
  'تعذّر حفظ أو تحميل إصدارات Artifact.':
      'Could not save or load Artifact versions.',
  'حجم الكود كبير جداً.': 'Code is too large.',
  'تم إغلاق المحادثة.': 'The conversation was closed.',
  'مقاطعة والحديث': 'Interrupt and speak',
  'تمت مقاطعة الرد الصوتي.': 'Voice reply interrupted.',
  'استخراج النص (OCR)': 'Extract text (OCR)',
  'جارٍ استخراج النص (OCR)…': 'Extracting text (OCR)…',
  'تم استخراج النص وإرفاقه.': 'Text extracted and attached.',
  'تعذّر استخراج النص. اختر نموذجاً يدعم الرؤية.':
      'Could not extract text. Choose a vision-capable model.',
  'تعذّر تحويل صفحات PDF إلى صور لقراءة النص.':
      'Could not render PDF pages for OCR.',
  'اختر صورة أو ملف PDF لاستخراج النص.':
      'Choose an image or PDF to extract text.',
  'لم يتم العثور على نص قابل للقراءة.': 'No readable text was found.',

  'محادثات MWAPI': 'MWAPI Chat',
  'الإعدادات': 'Settings',
  'لغة التطبيق': 'App language',
  'العربية': 'Arabic',
  'عربي': 'Arabic',
  'اللغة العربية': 'Arabic',
  'اللغة الإنجليزية': 'English',
  'الصوت والنطق': 'Voice and speech',
  'لغة الإملاء الصوتي': 'Dictation language',
  'لغة قراءة الردود': 'Read-aloud language',
  'تلقائي حسب لغة الرد': 'Automatic (reply language)',
  'إعدادات محرك الصوت': 'Speech engine settings',
  'إعداد الصوت العربي': 'Arabic voice setup',
  'إعداد قراءة النصوص': 'Text-to-speech setup',
  'إعداد الصوت وتحميل اللغة': 'Voice setup and language downloads',
  'فتح إعدادات النطق': 'Open speech settings',
  'تثبيت بيانات الصوت': 'Install voice data',
  'تثبيت أو تحديث محرك Google': 'Install or update Google speech engine',
  'افتح إعدادات تحويل النص إلى كلام واختر محركاً يدعم اللغة، مثل محرك Google.': 'Open text-to-speech settings and choose an engine that supports your language, such as Google.',
  'من إعدادات المحرك اختر «تثبيت بيانات الصوت» ونزّل اللغة المطلوبة.': 'In the engine settings, choose Install voice data and download the language you need.',
  'على أجهزة Samsung: الإعدادات ← الإدارة العامة ← تحويل النص إلى كلام.':
      'On Samsung devices: Settings → General management → Text-to-speech.',
  'بعد تثبيت الصوت، ارجع إلى المحادثة واضغط زر قراءة الرد مجدداً.': 'After installing the voice, return to the chat and try read aloud again.',
  'على أجهزة Apple، أدر أصوات النظام من إعدادات تسهيلات الاستخدام والصوت.': 'On Apple devices, manage system voices in accessibility and speech settings.',
  'تعذّر فتح الصفحة. ابحث في إعدادات الجهاز عن «تحويل النص إلى كلام»، أو عن Speech Recognition & Synthesis في Google Play.': 'Could not open the page. Search device settings for Text-to-speech or Speech Recognition & Synthesis in Google Play.',
  'تعذّر حفظ الإعدادات.': 'Could not save settings.',
  'رقم النسخة': 'Version',
  'الرصيد والاستخدام': 'Balance and usage',
  'هذه البوابة لا توفر بيانات الرصيد والاستخدام.':
      'This gateway does not provide balance and usage data.',
  'الذاكرة': 'Memory',
  'المفاتيح': 'Keys',
  'إعدادات البوابات': 'Gateway settings',
  'المحادثات والخصوصية': 'Chats and privacy',
  'حذف جميع المحادثات': 'Delete all conversations',
  'حذف جميع المحادثات؟': 'Delete all conversations?',
  'حذف السجل العام وسجل جميع المشاريع من الجهاز.':
      'Clear the general and project conversation history from this device.',
  'سيتم حذف كل المحادثات العامة ومحادثات جميع المشاريع مع ردودها ومرفقاتها. تبقى المشاريع وملفاتها والذاكرة والمفاتيح محفوظة.': 'All general and project conversations, replies, and attachments will be deleted. Projects, shared files, memory, and keys will be kept.',
  'تم حذف جميع المحادثات.': 'All conversations deleted.',
  'تعذّر حذف سجل المحادثات.': 'Could not delete conversation history.',
  'حذف المحادثة؟': 'Delete conversation?',
  'تعذّر حذف المحادثة. حاول مجدداً.':
      'Could not delete the conversation. Try again.',
  'إلغاء': 'Cancel',
  'حذف': 'Delete',
  'حفظ': 'Save',
  'متابعة': 'Continue',
  'إغلاق': 'Close',
  'اختيار': 'Select',
  'محادثة جديدة': 'New chat',
  'محادثة مؤقتة · Incognito': 'Temporary chat · Incognito',
  'محادثة مؤقتة': 'Temporary chat',
  'المشاريع': 'Projects',
  'مشروع': 'Project',
  'مشروع جديد': 'New project',
  'لا توجد مشاريع بعد.': 'No projects yet.',
  'سجل المحادثات': 'Conversation history',
  'لا توجد محادثات محفوظة بعد.': 'No saved conversations yet.',
  'الرئيسية': 'Home',
  'نقل المحادثة إلى مشروع': 'Move conversation to project',
  'إعدادات المشروع': 'Project settings',
  'المحادثات العامة': 'General conversations',
  'المحادثات': 'Conversations',
  'مفعّلة': 'On',
  'متوقفة': 'Off',
  'محادثة مؤقتة. تُحذف عند العودة للرئيسية أو فتح محادثة أخرى أو إغلاق التطبيق. الذاكرة معطّلة والطلبات تصل إلى بوابة الـAPI المختارة.': 'Temporary chat. It is discarded when you return home, open another chat or close the app. Memory is disabled and requests reach the selected API gateway.',
  'محادثة بصورة': 'Image conversation',
  'بلا اسم': 'Untitled',
  'اختيار النموذج': 'Select model',
  'معرّف النموذج': 'Model ID',
  'جارٍ التحميل…': 'Loading…',
  'تحديث القائمة': 'Refresh list',
  'يمكنك كتابة معرّف النموذج المتاح لمفتاحك يدوياً.':
      'You can manually enter a model ID available to your key.',
  'توليد صور': 'Image generation',
  'ويب تلقائي': 'Auto web',
  'بحث دائم': 'Always search',
  'بحث متعمّق': 'Deep research',
  'الويب متوقف': 'Web off',
  'بحث تلقائي': 'Automatic search',
  'يبحث عندما يحتاج معلومات حديثة. قد يرسل كلمات البحث إلى محرك البحث.': 'Searches when current information is needed. Search terms may be sent to the search engine.',
  'بحث دائماً': 'Always search',
  'اطلب البحث لكل رسالة، وقد تُرسل كلمات السؤال إلى محرك البحث.': 'Search on every message. Question terms may be sent to the search engine.',
  'بحث متعمّق · Deep Research': 'Deep Research',
  'يخطط لعدة محاور عامة، يبحث ويقرأ المصادر ثم يكتب تقريراً موثّقاً. يحتاج وقتاً وطلبين للنموذج على الأقل.': 'Plans several topics, searches and reads sources, then writes a cited report. Requires time and at least two model requests.',
  'إيقاف الويب': 'Turn web off',
  'الإجابة دون استخدام أدوات البحث والتصفح.':
      'Answer without web search or browsing tools.',
  'محرك البحث': 'Search engine',
  'تلقائي · DuckDuckGo وBing': 'Automatic · DuckDuckGo and Bing',
  'مفتاح Brave Search': 'Brave Search key',
  'اختياري. اترك الحقل فارغاً لاستخدام محركات البحث التلقائية.':
      'Optional. Leave blank to use the automatic search engines.',
  'متابعة المحادثة مع بوابة أخرى؟': 'Continue with another gateway?',
  'صورة من المعرض': 'Photo from gallery',
  'ملف': 'File',
  'PDF أو Word أو Excel أو CSV أو نص أو صورة':
      'PDF, Word, Excel, CSV, text or image',
  'نص': 'Text',
  'إرفاق': 'Attach',
  'إزالة المرفق': 'Remove attachment',
  'إرسال': 'Send',
  'صف الصورة…': 'Describe the image…',
  'اكتب رسالتك…': 'Write your message…',
  'شو الصورة اللي بدك ياها؟': 'What image would you like?',
  'شو حابب تسأل؟': 'What would you like to ask?',
  'اكتب وصف الصورة، وبيرجعلك النموذج صورة.':
      'Describe the image and the model will generate it.',
  'اكتب رسالة أو أرفق صورة.': 'Write a message or attach an image.',
  'المساعد': 'Assistant',
  'صورة مولّدة': 'Generated image',
  'المصادر ونتائج البحث': 'Sources and search results',
  'نسخ الرد': 'Copy reply',
  'قراءة الرد صوتياً': 'Read aloud',
  'جارٍ الاستماع…': 'Listening…',
  'جارٍ قراءة الإجابة…': 'Reading the reply…',
  'المحادثة الصوتية مفعّلة': 'Voice conversation on',
  'لغة التحدث': 'Speaking language',
  'إيقاف الصوت': 'Stop voice',
  'بدء المحادثة الصوتية': 'Start voice conversation',
  'إيقاف المحادثة الصوتية': 'Stop voice conversation',
  'إنهاء الإملاء': 'Finish dictation',
  'إملاء صوتي': 'Voice dictation',
  'جارٍ توليد الصورة…': 'Generating image…',
  'بانتظار الرد…': 'Waiting for reply…',
  'إيقاف': 'Stop',
  'إعادة حفظ الرد': 'Retry saving reply',
  'إعادة طلب الرد': 'Retry reply',
  'إعادة طلب الرد بدون بث': 'Retry without streaming',
  'تم إيقاف الرد. يمكنك إعادة طلبه.': 'Reply stopped. You can retry it.',
  'تم إيقاف الرد قبل اكتماله.': 'Reply stopped before completion.',
  'تعذّر حفظ الرد الجزئي.': 'Could not save the partial reply.',
  'تم إعداد المحتوى.': 'Content is ready.',
  'إضافة مفتاح': 'Add key',
  'تسمية المفتاح': 'Rename key',
  'تسمية': 'Rename',
  'المفتاح الأساسي': 'Primary key',
  'الاسم': 'Name',
  'اسم المفتاح': 'Key name',
  'خيارات المفتاح': 'Key options',
  'حذف (يلزم مفتاح واحد على الأقل)': 'Delete (at least one key required)',
  'يُحذف المفتاح من هذا الجهاز فقط، ويبقى صالحاً في حسابك لدى الخدمة.': 'The key will be removed from this device and remains valid with the provider.',
  'في المفتاح أحرف غير صالحة. احذفه وأضفه من جديد.':
      'The key contains invalid characters. Remove it and add it again.',
  'اختر الخدمة وألصق مفتاحها. يُحفظ المفتاح في مخزن الجهاز الآمن ويُستخدم فقط مع هذه البوابة.': 'Choose the service and paste its key. It is stored securely on this device and is used only with this gateway.',
  'بوابة API': 'API gateway',
  'MWAPI (افتراضي)': 'MWAPI (default)',
  'بوابة مخصصة / Sub2API': 'Custom gateway / Sub2API',
  'اكتب عنوان API الأساسي بحسب توثيق الخدمة.':
      'Enter the base API URL from the service documentation.',
  'بروتوكول المحادثة': 'Chat protocol',
  'Sub2API · تلقائي': 'Sub2API · auto',
  'بوابة MWAPI · الحصول على مفتاح': 'MWAPI gateway · Get a key',
  'لصق': 'Paste',
  'جارٍ الحفظ…': 'Saving…',
  'حفظ ومتابعة': 'Save and continue',
  'الاتصال الحالي': 'Current connection',
  'MWAPI هي البوابة الافتراضية. يمكنك اختيار خدمة أخرى أو إضافة عنوان Sub2API خاص بك. لكل اتصال مفتاحه الخاص.': 'MWAPI is the default gateway. Choose another service or add your own Sub2API URL. Each connection has its own API key.',
  'فتح بوابة MWAPI': 'Open MWAPI gateway',
  'إضافة بوابة ومفتاح': 'Add gateway and key',
  'إضافة معلومة': 'Add memory',
  'تعديل المعلومة': 'Edit memory',
  'استخدام الذاكرة': 'Use memory',
  'يتذكر المساعد التفضيلات والمعلومات المحفوظة عبر المحادثات. تُحفظ على الجهاز وتضاف إلى سياق الرد عند التفعيل.': 'The assistant remembers saved preferences and facts across conversations. They are stored on this device and included in reply context when enabled.',
  'لا توجد معلومات محفوظة. قل للمساعد «تذكّر أنني…» أو أضف معلومة هنا.': 'No saved memories. Ask the assistant to remember something, or add an entry here.',
  'معلومة محفوظة': 'Saved memory',
  'نسيان المعلومة': 'Forget memory',
  'مثلاً: أفضّل الأمثلة باللغة العربية.':
      'For example: I prefer examples in English.',
  'تم تحديث الذاكرة.': 'Memory updated.',
  'تم حذف معلومة من الذاكرة.': 'Memory entry deleted.',
  'تم حفظ المشروع.': 'Project saved.',
  'حذف المشروع؟': 'Delete project?',
  'سيتم حذف تعليمات المشروع وملفاته المشتركة، وستعود المحادثات إلى القائمة العامة.': 'Project instructions and shared files will be deleted, and conversations will return to the general history.',
  'حذف المشروع': 'Delete project',
  'اسم المشروع': 'Project name',
  'تعليمات مشتركة': 'Shared instructions',
  'طريقة الإجابة، خلفية المشروع أو قواعد العمل…':
      'Answer style, project background or working rules…',
  'حفظ المشروع': 'Save project',
  'الملفات المشتركة': 'Shared files',
  'تتاح هذه الملفات لمحادثات المشروع مع استرجاع المقاطع المناسبة وتحليل الجداول. الحد 8 ملفات / 15 ميغابايت.': 'These files are available to project chats for retrieval and table analysis. Limit: 8 files / 15 MB.',
  'إزالة الملف من المشروع': 'Remove file from project',
  'إضافة ملف مشترك': 'Add shared file',
  'رصيد المحفظة': 'Wallet balance',
  'حصة المفتاح': 'Key quota',
  'المستخدم من الحصة': 'Quota used',
  'المتبقي من الحصة': 'Quota remaining',
  'المتبقي': 'Remaining',
  'المتبقي خلال ٥ ساعات': 'Remaining over 5 hours',
  'المتبقي خلال يوم': 'Remaining over 1 day',
  'المتبقي خلال ٧ أيام': 'Remaining over 7 days',
  'حد اليوم': 'Daily limit',
  'حد الأسبوع': 'Weekly limit',
  'حد الشهر': 'Monthly limit',
  'استهلاك اليوم': 'Daily usage',
  'استهلاك الأسبوع': 'Weekly usage',
  'استهلاك الشهر': 'Monthly usage',
  'انتهاء الصلاحية': 'Expiry',
  'الطلبات · اليوم': 'Requests · Today',
  'الطلبات · الإجمالي': 'Requests · Total',
  'الرموز · اليوم': 'Tokens · Today',
  'الرموز · الإجمالي': 'Tokens · Total',
  'التكلفة · اليوم': 'Cost · Today',
  'التكلفة · الإجمالي': 'Cost · Total',
  'تعذّر جلب بيانات الاستخدام.': 'Could not load usage data.',
  'لم ترسل الخدمة بيانات رصيد أو استخدام لهذا المفتاح.':
      'The service did not return balance or usage data for this key.',
  'تحديث': 'Refresh',
  'صفحة تفاعلية': 'Interactive page',
  'رسم SVG': 'SVG drawing',
  'مستند Markdown': 'Markdown document',
  'ملف كود': 'Code file',
  'تعذّر فتح المعاينة. يمكنك عرض الكود أو تنزيل الملف.':
      'Could not open the preview. View the code or download the file.',
  'المعاينة غير متاحة على هذا الجهاز.':
      'Preview is unavailable on this device.',
  'تم حفظ الملف.': 'File saved.',
  'تعذّر حفظ الملف.': 'Could not save file.',
  'نسخ Artifact': 'Copy artifact',
  'تم النسخ.': 'Copied.',
  'تم النسخ': 'Copied',
  'تنزيل الملف': 'Download file',
  'معاينة': 'Preview',
  'الكود': 'Code',
  'نسخ': 'Copy',
  'نسخ الكود': 'Copy code',
  'فتح Artifact': 'Open artifact',
  'صورة': 'Image',
  'حفظ في المعرض': 'Save to gallery',
  'مشاركة': 'Share',
  'رسمة من الرد': 'Drawing from reply',
  'تعذّر عرض الرسمة. افتح الكود.':
      'Could not display the drawing. Open its code.',
  'إخفاء الكود': 'Hide code',
  'عرض الكود': 'Show code',
  'اسمح للتطبيق بإضافة الصور من إعدادات الجهاز.':
      'Allow the app to add photos in device settings.',
  'تعذّر حفظ الصورة في المعرض.': 'Could not save the image to the gallery.',
  'تعذّر تجهيز الصورة.': 'Could not prepare the image.',
  'حُفظت الصورة في معرض الصور.': 'Image saved to gallery.',
  'تعذّر تحويل الرسمة إلى صورة.': 'Could not convert the drawing to an image.',
  'لا يمكن فتح هذا الرابط.': 'This link cannot be opened.',
  'تعذّر فتح الرابط.': 'Could not open the link.',
  'تعذّر فتح المصدر.': 'Could not open the source.',
  'تعذّرت قراءة المفاتيح. أعد المحاولة': 'Could not read your keys. Try again',
  'تعذّر حفظ المفاتيح على الجهاز.': 'Could not save keys on this device.',
  'تعذّر حفظ المفتاح في مخزن الجهاز الآمن.':
      'Could not save the key in secure storage.',
  'أدخل عنوان HTTPS أساسياً صالحاً، دون مسار طلب كامل.':
      'Enter a valid HTTPS base URL without the full request path.',
  'ألصق مفتاح API صالحاً.': 'Paste a valid API key.',
  'في المفتاح أحرف لا تكون في مفاتيح API. ألصقه من جديد.':
      'The key contains invalid API key characters. Paste it again.',
  'في مفتاح API الحالي أحرف لا تكون في المفاتيح، مثل حرف عربي. احذفه من «المفاتيح» وأضفه من جديد.': 'The current API key contains invalid characters. Remove it in Keys and add it again.',
  'تعذّر حفظ إعدادات البوابة.': 'Could not save gateway settings.',
  'تعذّر حفظ إعداد البحث.': 'Could not save search settings.',
  'مفتاح البحث يحتوي على أحرف غير صالحة.':
      'Search key contains invalid characters.',
  'تعذّر حفظ مفتاح البحث.': 'Could not save the search key.',
  'تعذّر فتح سجل المحادثات على الجهاز.':
      'Could not open conversation history on this device.',
  'تعذّرت قراءة المحادثة.': 'Could not read the conversation.',
  'تعذّر نقل المحادثة.': 'Could not move the conversation.',
  'تم حذف المحادثة. افتح محادثة جديدة.':
      'This conversation was deleted. Open a new chat.',
  'تعذّر قراءة الذاكرة.': 'Could not read memory.',
  'تعذّر تحديث الذاكرة.': 'Could not update memory.',
  'اكتب معلومة تتراوح بين حرف واحد و600 حرف.':
      'Enter a memory between 1 and 600 characters.',
  'الذاكرة ممتلئة. احذف معلومة قديمة أولاً.':
      'Memory is full. Delete an old memory first.',
  'تعذّر الحفظ. ربما توجد معلومة مماثلة.':
      'Could not save. A similar memory may already exist.',
  'تعذّر قراءة ملفات المشروع.': 'Could not read project files.',
  'تعذّر تحديث المشروع.': 'Could not update the project.',
  'أدخل اسماً صالحاً وتعليمات لا تتجاوز 6000 حرف.':
      'Enter a valid name and instructions of up to 6,000 characters.',
  'الحد الأقصى للمشروع 8 ملفات بمجموع 15 ميغابايت.':
      'Projects support up to 8 files totalling 15 MB.',
  'تعذّر فتح الملف من الجهاز.': 'Could not open the file on this device.',
  'تعذّر فتح الصورة من الجهاز.': 'Could not open the image on this device.',
  'اختر صورة حجمها 5 ميغابايت أو أقل.': 'Choose an image of 5 MB or less.',
  'اختر ملفاً حجمه 10 ميغابايت أو أقل.': 'Choose a file of 10 MB or less.',
  'لا يمكن إرسال هذا النوع من الملفات. أرسل PDF أو Word (docx) أو Excel (xlsx) أو CSV أو ملفاً نصياً أو صورة.': 'Unsupported file type. Choose PDF, Word (docx), Excel (xlsx), CSV, a text file or an image.',
  'تعذّرت قراءة ملف Excel (xlsx).': 'Could not read Excel (xlsx) file.',
  'بيانات Excel المستخرجة تتجاوز 2 ميغابايت.':
      'Extracted Excel data exceeds 2 MB.',
  'لم أجد نصاً في مستند Word.': 'No text was found in the Word document.',
  'نص الملف أطول من 2 ميغابايت. أرسل جزءاً منه أو لخّصه.':
      'File text exceeds 2 MB. Send an excerpt or summary.',
  'لم أجد بيانات قابلة للقراءة في الملف الجدولي.':
      'No readable table data was found.',
  'مستند Word تالف أو غير مدعوم.': 'Word document is damaged or unsupported.',
  'تعذّرت قراءة مستند Word.': 'Could not read Word document.',
  'اختر صورة JPEG أو PNG أو WebP أو GIF.':
      'Choose a JPEG, PNG, WebP or GIF image.',
  'الملف الجدولي يتجاوز 200 ألف خلية.': 'Table exceeds 200,000 cells.',
  'هناك حقل CSV غير مغلق بعلامة اقتباس.': 'A CSV field has an unclosed quote.',
  'حجم بيانات Excel غير المضغوطة يتجاوز 32 ميغابايت.':
      'Uncompressed Excel data exceeds 32 MB.',
  'ملف Excel يتجاوز 200 ألف خلية.': 'Excel file exceeds 200,000 cells.',
  'لم أجد خلايا قابلة للقراءة في ملف Excel.':
      'No readable cells were found in the Excel file.',
  'تعذّرت قراءة بيانات المصنف المحفوظ.': 'Could not read saved workbook data.',
  'نماذج الصور تأخذ وصفاً نصياً فقط. أزل المرفق.':
      'Image models require a text description. Remove the attachment.',
  'تعذّر إكمال العملية. حاول مجدداً.':
      'Could not complete the operation. Try again.',
  'انتهت مهلة الاتصال. قد يكون الطلب وصل إلى الخدمة.':
      'Connection timed out. The request may have reached the service.',
  'تعذّر الاتصال. تحقق من الإنترنت.':
      'Could not connect. Check your internet connection.',
  'انقطع الاتصال بالخدمة.': 'Connection to the service was interrupted.',
  'تعذّر تجهيز الطلب. تحقق من مفتاح API.':
      'Could not prepare the request. Check your API key.',
  'لم تقبل الخدمة بيانات الاعتماد.': 'The service rejected the credentials.',
  'رفضت طبقة الحماية الطلب وأرسلت صفحة تحقق.': 'The security layer rejected the request and returned a verification page.',
  'رفضت الخدمة الوصول إلى هذا المسار.':
      'The service denied access to this endpoint.',
  'الرصيد المتاح غير كافٍ.': 'Insufficient available balance.',
  'حجم المحادثة كبير. جرّب صورة أصغر أو افتح محادثة جديدة.':
      'Conversation is too large. Try a smaller image or start a new chat.',
  'بلغت حد الاستخدام. حاول لاحقاً.': 'Usage limit reached. Try again later.',
  'تحقق من توفر النموذج ودعمه للطلب.':
      'Check that the model is available and supports the request.',
  'تعذّر إكمال الطلب لدى الخدمة.':
      'The service could not complete the request.',
  'وصل رد غير متوقع من الخدمة.': 'The service returned an unexpected response.',
  'تعذّر قراءة قائمة النماذج.': 'Could not read the model list.',
  'تعذّر جلب النماذج.': 'Could not load models.',
  'اكتب سؤالاً أو موضوعاً للبحث المتعمّق.':
      'Enter a question or topic for deep research.',
  'جارٍ إعداد خطة البحث المتعمّق…': 'Planning deep research…',
  'تعذّر إعداد خطة البحث. حاول صياغة السؤال بوضوح.':
      'Could not plan the research. Try a clearer question.',
  'لم تُرجع الخدمة خطة بحث متعددة المحاور صالحة.':
      'The service did not return a valid multi-topic research plan.',
  'جارٍ استخراج النص من ملفات PDF…': 'Extracting PDF text…',
  'جارٍ استرجاع المقاطع وتحليل الملفات محلياً…':
      'Retrieving excerpts and analysing files locally…',
  'جارٍ استرجاع مقاطع من الملفات…': 'Retrieving file excerpts…',
  'جارٍ حساب نتائج تحليل البيانات…': 'Calculating data analysis results…',
  'جارٍ البحث في الإنترنت…': 'Searching the web…',
  'جارٍ قراءة صفحة ويب…': 'Reading a web page…',
  'جارٍ الاتصال بخدمة النموذج…': 'Connecting to the model…',
  'جارٍ استقبال الرد…': 'Receiving reply…',
  'تم الاتصال، بانتظار الرد…': 'Connected, waiting for reply…',
  'النموذج يفكّر…': 'Model is thinking…',
  'وصل جزء غير صالح من بث الرد.':
      'Received an invalid part of the response stream.',
  'انقطع بث الرد قبل اكتماله.': 'Response stream ended before completion.',
  'لم ترسل الخدمة أي محتوى للرد خلال المهلة. يمكنك إعادة الطلب بدون بث.': 'No response content was received before the timeout. Try again without streaming.',
  'انتهت مهلة انتظار الرد.': 'Timed out waiting for the reply.',
  'انقطع الاتصال أثناء بث الرد.':
      'Connection interrupted while streaming the reply.',
  'لم تُرجع الخدمة رداً نصياً.': 'The service returned no text reply.',
  'تعذّر التحقق عبر الإنترنت.': 'Could not verify online.',
  'تعذّر الوصول إلى بعض نتائج البحث.':
      'Some search results could not be accessed.',
  'البحث التلقائي غير مدعوم لهذا النموذج. يمكنك اختيار البحث دائماً.': 'This model does not support automatic search. You can select Always search.',
  'تعذّر إكمال استدعاء أدوات النموذج.': 'Could not complete model tool calls.',
  'بلغ البحث الحد الأقصى لخطوات الأدوات.':
      'Search reached the maximum tool steps.',
  'أوقفت الخدمة الرد بسبب خطأ أثناء المعالجة.':
      'The service stopped responding due to a processing error.',
  'وصلت صورة غير صالحة من الخدمة.': 'The service returned an invalid image.',
  'لم تُرجع الخدمة صورة.': 'The service returned no image.',
  'وصلت الصورة بصيغة لا يعرضها التطبيق.': 'The image format is unsupported.',
  'عنوان تنزيل الصورة غير صالح.': 'Invalid image download URL.',
  'تعذّر تنزيل الصورة بسبب كثرة التحويلات.':
      'Could not download the image due to too many redirects.',
  'انتهت مهلة تنزيل الصورة.': 'Image download timed out.',
  'انقطع الاتصال أثناء تنزيل الصورة.':
      'Connection interrupted while downloading the image.',
  'خدمة الصوت غير متاحة على هذا الجهاز.':
      'Voice service is unavailable on this device.',
  'تعذّر التعرف على الكلام.': 'Could not recognise speech.',
  'طلب الصوت غير صالح.': 'Invalid voice request.',
  'ملفات الصوت لهذه اللغة غير مثبتة على الجهاز.':
      'Voice data for this language is not installed.',
  'محرك قراءة النصوص الحالي لا يدعم هذه اللغة.':
      'The current speech engine does not support this language.',
  'خدمة قراءة النصوص غير متوفرة على الجهاز.':
      'Text-to-speech is unavailable on this device.',
  'تعذّر تشغيل قراءة الرد صوتياً.': 'Could not read the reply aloud.',
  'اسمح للتطبيق باستخدام التعرف على الكلام.':
      'Allow the app to use speech recognition.',
  'اسمح للتطبيق باستخدام الميكروفون.': 'Allow the app to use the microphone.',
  'التعرف على الكلام غير متاح لهذه اللغة.':
      'Speech recognition is unavailable for this language.',
  'الميكروفون غير متاح.': 'Microphone unavailable.',
  'تعذّر التعرف على الكلام. تحقق من الاتصال وإعدادات اللغة.':
      'Could not recognise speech. Check connection and language settings.',
  'تعذّر تشغيل الميكروفون.': 'Could not start the microphone.',
  'الصوت لهذه اللغة غير متاح.': 'Voice is unavailable for this language.',
  'تعذّر تشغيل الصوت.': 'Could not play audio.',
  'خدمة التعرف على الكلام غير متوفرة على الجهاز.':
      'Speech recognition is unavailable on this device.',
  'لم أسمع كلاماً واضحاً. حاول مرة أخرى.':
      'No clear speech detected. Try again.',
  'اسمح باستخدام الميكروفون.': 'Allow microphone access.',
  'تعذّر الاتصال بخدمة التعرف على الكلام.':
      'Could not connect to speech recognition.',
  'تعذّر التعرف على الكلام. تحقق من إعدادات اللغة والصوت.':
      'Could not recognise speech. Check language and voice settings.',
  'جارٍ تنفيذ الكود محلياً…': 'Running code locally…',
  'جارٍ إنشاء الملف…': 'Creating the file…',
  'تعذّر إنشاء ملف PDF على هذا الجهاز.':
      'Could not generate a PDF on this device.',
  'تنفيذ الكود': 'Run code',
  'تم تنفيذ الكود': 'Code executed',
  'تعذّر تنفيذ الكود': 'Code execution failed',
  'Python · تنفيذ محلي': 'Python · Local execution',
  'مخرجات التنفيذ': 'Execution output',
  'النتيجة': 'Result',
  'خطأ التنفيذ': 'Execution error',
  'يدعم تنفيذ Python المحلي الحسابات والقوائم والحلقات ضمن حدود آمنة، دون مكتبات خارجية.': 'Local Python execution supports bounded calculations, lists and loops without external libraries.',
  'تم الاحتفاظ بنتائج الأدوات المحلية رغم تعذّر إكمال رد النموذج.': 'Local tool results were retained because the model could not finish its reply.',
};
