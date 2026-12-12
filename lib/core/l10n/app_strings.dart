enum AppLanguage { en, hi }

class AppStrings {
  AppStrings(this.lang);
  final AppLanguage lang;

  bool get isHi => lang == AppLanguage.hi;

  String get appName => 'Nimo AI';
  String get chatTab => isHi ? 'चैट' : 'Chat';
  String get codeTab => isHi ? 'कोड' : 'Code';
  String get previewTab => isHi ? 'प्रिव्यू' : 'Preview';

  String get emptyHeadline =>
      isHi ? 'आज आप क्या बनाना चाहते हैं?' : 'What do you want to build today?';
  String get emptySubhead => isHi
      ? 'अपने ऐप का वर्णन करें या तुरंत शुरू करने के लिए टेम्पलेट चुनें।'
      : 'Describe an app in plain words, or try a starter right away.';

  String get inputHint =>
      isHi ? 'अपने ऐप के बारे में लिखें…' : 'Describe your app…';
  String get chatInputHint =>
      isHi ? 'कुछ भी पूछें…' : 'Ask anything…';
  String get chatModeLabel => isHi ? 'चैट' : 'Chat';
  String get builderModeLabel => isHi ? 'बिल्डर' : 'Builder';
  String get stop => isHi ? 'रोकें' : 'Stop';
  String get send => isHi ? 'भेजें' : 'Send';

  String get openPreview => isHi ? 'प्रिव्यू खोलें' : 'Open Preview';
  String get exportApp => isHi ? 'ऐप एक्सपोर्ट' : 'Export App';
  String get refresh => isHi ? 'रिफ्रेश' : 'Refresh';
  String get tapToEdit => isHi ? 'टैप करके बदलें' : 'Tap to Edit';
  String get fixAutomatically =>
      isHi ? 'अपने आप ठीक करें' : 'Fix Automatically';
  String get previewErrorTitle =>
      isHi ? 'प्रिव्यू में समस्या आई' : 'Preview hit a snag';

  String get newProject => isHi ? 'नया प्रोजेक्ट' : 'New Project';
  String get recentProjects => isHi ? 'हाल के प्रोजेक्ट्स' : 'Recent Projects';
  String get modelManager => isHi ? 'मॉडल मैनेजर' : 'Model Manager';
  String get whatsNew => isHi ? 'नया क्या है' : "What's New";
  String get integrations => isHi ? 'इंटीग्रेशन' : 'Integrations';
  String get buildHistory => isHi ? 'बिल्ड इतिहास' : 'Build History';
  String get systemLogs => isHi ? 'सिस्टम लॉग्स' : 'System Logs';
  String get storageCleaner => isHi ? 'स्टोरेज क्लीनर' : 'Storage Cleaner';
  String get appearance => isHi ? 'थीम और रंग' : 'Appearance';
  String get settings => isHi ? 'सेटिंग्स' : 'Settings';
  String get languageLabel => isHi ? 'भाषा (हिन्दी)' : 'Language (English)';
  String get help => isHi ? 'सहायता' : 'Get Help';
  String get guestFooter =>
      isHi ? 'अतिथि • ऑफ़लाइन स्थानीय मोड' : 'Guest • Local on-device mode';
}
