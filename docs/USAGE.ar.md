# استخدام byt3-vm

[English](USAGE.md) | العربية

مرجع السكربتات وما بعد التجهيز. لبناء المختبر من البداية اقرأ [GUIDE.md](../GUIDE.ar.md).

## كيف تعمل الأجزاء معاً

```mermaid
flowchart LR
  A["new-identity.sh<br/>على جهازك"] --> B["setup.ps1<br/>داخل ويندوز"]
  B --> P["prepare"] --> I["install"] --> E["replace-edge"] --> S["setup-shell"] --> H["hide-vm"] --> V["verify"]
  V --> N["network.ps1 و isolation.sh"] --> T["test-isolation.ps1"] --> C["snapshot"]
```

## بعد التجهيز: أين أجد كل شيء؟

<div dir="rtl">

| ما تبحث عنه | مكانه |
|---|---|
| الأدوات | مجلد الاختصارات على سطح المكتب، مرتبة من `01-Static-PE` إلى `09-Utilities` |
| فتح ملف بأداة | الزر الأيمن على exe أو dll أو sys أو scr، ثم Open in |
| أدوات سطر الأوامر | من أي نافذة: `floss` و`capa` و`strings` و`7z` وغيرها |
| شرح كل أداة | ملف HTML على سطح المكتب |
| الأسماء العشوائية ونتيجة كل خطوة | `report.md` على سطح المكتب |

</div>

أسماء المجلدات وبعض البرامج عشوائية، لأن بعض العينات تبحث عن أسماء أدوات التحليل. لا تحتاج إلى حفظها.

## السكربتات

### على جهازك (لينكس)

<div dir="rtl">

| الأمر | الوظيفة |
|---|---|
| `new-identity.sh VM` | هوية عتاد عشوائية، والآلة مطفأة |
| `new-identity.sh VM --profile dell --kind laptop` | شركة ونوع محددان: dell وhp وlenovo وasus وacer وmsi |
| `new-identity.sh VM --disk-gb 120` | تكبير الديسك، قبل أول snapshot |
| `new-identity.sh VM --show` أو ‎`--revert` | عرض الهوية أو الرجوع إلى الأصل |
| `isolation.sh check WIN DEBIAN` | فحص فقط، لا يغير شيئاً |
| `isolation.sh on WIN DEBIAN` | نقل الآلتين إلى الشبكة الداخلية |
| `isolation.sh off WIN` | إعادة ويندوز إلى الإنترنت. لا تستخدمه بعد تشغيل عينة |
| `isolation.sh manage-on` أو `manage-off DEBIAN` | توصيل كارت الإدارة أو فصله |

</div>

### داخل ويندوز (PowerShell كمسؤول)

<div dir="rtl">

| الأمر | الوظيفة |
|---|---|
| `setup.ps1` | كل الخطوات. خيارات: ‎`-Level` و‎`-AcceptLicenses` و‎`-KeepEdge` و‎`-NoHide` و‎`-KeepName` و‎`-NoWatch` |
| `setup.ps1 -Stop` | إلغاء الإكمال التلقائي بعد إعادة التشغيل |
| `prepare.ps1 -DryRun` | عرض ما سيتغير دون تنفيذه |
| `prepare.ps1 -Only Debloat` | جزء واحد: Updates وDefender وDebloat وPrivacy وSettings |
| `install.ps1 -Level advanced` | الانتقال إلى مستوى أعلى، وينزّل الفرق فقط |
| `install.ps1 -Only Ghidra,capa` | أدوات محددة |
| `setup-shell.ps1` أو ‎`-Undo` | إضافة القائمة والاختصارات أو إزالتها |
| `hide-vm.ps1 -ComputerName NAME` | اسم جهاز تختاره |
| `network.ps1 -Lab` أو ‎`-Online` | عنوان المختبر أو العنوان التلقائي |
| `test-isolation.ps1` أو ‎`-NoServer` | إثبات العزل والإنترنت المزيف يعمل أو متوقف |
| `watch.ps1` أو ‎`-Remove` | تركيب المراقب الذي ينبهك إن عاد شيء، أو إزالته |
| `verify.ps1` أو ‎`-Isolated` | الفحص العام |
| `verify.ps1 -Cleanup` | حذف السكربتات والمثبّتات قبل الـ snapshot النهائية |
| `show-identity.ps1` | ما تراه البرامج من هوية العتاد |

</div>

> [!NOTE]
> بعد ‎`-Cleanup` لا تبقى السكربتات داخل ويندوز، ومعها ذاكرة الأسماء العشوائية. لإضافة أدوات لاحقاً ارجع إلى snapshot سابقة للتنظيف، أو جهّز الآلة من جديد.

## إضافة أداة أو تحديثها
كل أداة عنصر في `guest/manifest.json`. انسخ عنصراً مشابهاً وعدّل:
- الحقول `name` و`version` و`category` و`level`
- رابط التنزيل من الموقع الرسمي للأداة
- الحقل `sha256` المنشور في الموقع الرسمي، لا الذي حسبته من ملف نزّلته
- الحقل `check`: مسار البرنامج بعد التثبيت، وبه يعرف السكربت أن الأداة موجودة

ثم جرّب: ‎`.\install.ps1 -Only NAME -DryRun`. لتظهر الأداة في القائمة والاختصارات أضفها إلى `setup-shell.ps1`.
