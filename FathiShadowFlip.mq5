//+------------------------------------------------------------------+
//|                                              FathiShadowFlip.mq5 |
//|  M1 "Shadow then colour flip" scalper                            |
//|  - Entry : candle prints a shadow (min..max pips) and then       |
//|            flips colour (red->green = BUY, green->red = SELL)    |
//|  - Stop  : behind the shadow (SELL adds the live spread)         |
//|  - Manage: TP by R/R, break-even, partial close, trailing        |
//|  - Filter: Tehran-time sessions / blocked windows / weekdays     |
//|  - Visual: trade marks, stats panel, history scanner             |
//+------------------------------------------------------------------+
#property copyright "Fathi"
#property version   "1.06"
#property description "Shadow + colour-flip M1 scalper with Tehran-time filter, risk manager, BE/trailing and history scanner."

#include <Trade\Trade.mqh>

//--- enums
enum ENUM_PIP_MODE   { PIP_AUTO = 0,      // خودکار (طلا ۰.۱۰ ، فارکس ۳/۵ رقمی ۱۰ پوینت)
                       PIP_CUSTOM = 1 };  // مقدار دلخواه
enum ENUM_RISK_MODE  { RISK_PERCENT = 0,  // درصد از حساب
                       RISK_MONEY = 1,    // مبلغ ثابت برای هر معامله
                       RISK_FIXED_LOT = 2 }; // لات ثابت
enum ENUM_RISK_BASE  { BASE_BALANCE = 0,  // بالانس
                       BASE_EQUITY = 1 }; // اکوییتی
enum ENUM_TRAIL_MODE { TRAIL_OFF = 0,        // خاموش
                       TRAIL_FIXED_PIPS = 1, // فاصله ثابت (پیپ)
                       TRAIL_CANDLE = 2 };   // پشت N کندل قبلی
enum ENUM_BROKER_TZ  { BTZ_AUTO = 0,      // خودکار (فقط حساب زنده: سرور در برابر GMT)
                       BTZ_MANUAL = 1 }; // دستی (مقدار پایین)

//+------------------------------------------------------------------+
//| INPUTS                                                           |
//+------------------------------------------------------------------+
//--------------------------------------------------------------------
// ۱. سیگنال - شرط معتبر بودن «شدو و بعد تغییر رنگ کندل»
//--------------------------------------------------------------------
input group "=== ۱. سیگنال (شدو + تغییر رنگ) ==="
// تایم فریمی که کندل‌هایش بررسی می‌شود. استراتژی برای ۱ دقیقه طراحی شده؛ ربات روی هر چارتی قابل اجراست.
input ENUM_TIMEFRAMES InpSignalTF        = PERIOD_M1;  // تایم فریم سیگنال
// کمترین اندازه شدو. خرید: Open منهای Low. فروش: High منهای Open. شدوی کوچک‌تر نادیده گرفته می‌شود.
input double InpMinShadowPips            = 3.0;        // حداقل شدو (پیپ)
// بیشترین اندازه شدو. شدوی بزرگ‌تر یعنی کندل خیلی پرنوسان است و سیگنال رد می‌شود (حداکثر استاپ را هم محدود می‌کند).
input double InpMaxShadowPips            = 30.0;       // حداکثر شدو (پیپ)
// قیمت باید به این اندازه از Open کندل رد شود تا ورود انجام شود (۰ = همان لحظه تغییر رنگ).
// برای حذف تغییر رنگ‌های فیک دور Open عدد را کمی بالا ببر (مثلا ۰.۵).
input double InpFlipConfirmPips          = 0.0;        // فاصله تایید تغییر رنگ از Open (پیپ)
// جلوگیری از ورود دیرهنگام: اگر تغییر رنگ قبلا اتفاق افتاده و قیمت بیشتر از این مقدار دور شده، ورود انجام نمی‌شود.
// وقتی کاربرد دارد که ورود به خاطر محدودیت‌ها (سقف معامله و فیلترها) رد شده و وسط کندل آزاد شود. ۰ = غیرفعال.
input double InpMaxEntryDistPips         = 5.0;        // حداکثر فاصله قیمت از نقطه تغییر رنگ برای ورود (پیپ، ۰=خاموش)
// فعال یا غیرفعال کردن هر جهت معامله.
input bool   InpEnableBuy                = true;       // اجازه خرید (BUY)
input bool   InpEnableSell               = true;       // اجازه فروش (SELL)
// در یک کندل ممکن است چند بار تغییر رنگ رخ دهد؛ این عدد تعداد ورود مجاز در هر جهت برای هر کندل است.
input int    InpMaxTradesPerCandle       = 1;          // حداکثر ورود در هر کندل برای هر جهت
// روشن = اگر روی یک کندل معامله‌ای باز شده و همان کندل دوباره تغییر رنگ داد، معامله خلاف جهت در همان کندل باز نمی‌شود.
// خاموش = تغییر رنگ برعکس در همان کندل هم می‌تواند معامله جدید باز کند.
input bool   InpBlockOppositeSameCandle  = true;       // ممنوعیت ورود خلاف جهت در همان کندلی که معامله باز شده
// روشن = کندل قبلی (آخرین کندل بسته‌شده) باید هم‌رنگ جهت معامله باشد:
// خرید فقط اگر کندل قبلی سبز (Close > Open) بوده، فروش فقط اگر کندل قبلی قرمز (Close < Open) بوده.
// کندل دوجی (Close = Open) هیچ‌کدام حساب نمی‌شود. خاموش = بدون این شرط (رفتار قبلی).
input bool   InpRequirePrevSameColor     = false;      // الزام هم‌رنگ بودن کندل قبلی با جهت معامله
// نکته: این قفل فقط به همان کندل مربوط است؛ کندل بعدی دوباره آزاد است.

//--------------------------------------------------------------------
// ۲. پیپ - تعریف یک پیپ برای همه تنظیمات پیپی
//--------------------------------------------------------------------
input group "=== ۲. تعریف پیپ ==="
// خودکار: طلا (XAUUSD/GOLD) = ۰.۱۰ دلار، نقره = ۰.۰۱، فارکس ۳ و ۵ رقمی = ۱۰ پوینت، بقیه = ۱ پوینت.
// دلخواه: از مقدار پایین استفاده می‌شود (واحد قیمت؛ مثلا ۰.۱۰ برای طلا، ۰.۰۰۰۱ برای EURUSD).
input ENUM_PIP_MODE InpPipMode           = PIP_AUTO;   // روش تعریف پیپ
input double InpCustomPip                = 0.10;       // اندازه پیپ دلخواه (واحد قیمت)

//--------------------------------------------------------------------
// ۳. استاپ لاس
//--------------------------------------------------------------------
input group "=== ۳. استاپ لاس ==="
// فاصله اضافه بعد از انتهای شدو. استاپ خرید = Low منهای بافر. استاپ فروش = High به علاوه بافر (و اسپرد).
input double InpSLBufferPips             = 0.5;        // بافر اضافه پشت شدو (پیپ)
// استاپ فروش با قیمت Ask فعال می‌شود؛ پس اسپرد لحظه‌ای به استاپ اضافه می‌شود تا فقط به خاطر اسپرد استاپ نخوری.
input bool   InpSellAddSpread            = true;       // فروش: اضافه کردن اسپرد لحظه‌ای به استاپ
// تا وقتی اسپرد از این مقدار بیشتر است معامله جدید باز نمی‌شود (محافظت در خبر و ساعت رول‌اور). ۰ = غیرفعال.
input double InpMaxSpreadPips            = 5.0;        // حداکثر اسپرد مجاز برای ورود (پیپ، ۰=خاموش)

//--------------------------------------------------------------------
// ۴. حد سود / فری کردن / خروج پله‌ای   (R = فاصله استاپ اولیه همان معامله)
//--------------------------------------------------------------------
input group "=== ۴. حد سود / فری / خروج پله‌ای ==="
// حد سود ثابت به نسبت ریسک. مثلا ۲.۰ یعنی هدف دو برابر فاصله استاپ. ۰ = بدون حد سود.
input double InpTPRR                     = 2.0;        // حد سود بر حسب R (۰=بدون TP)
// لحاظ کردن اسپرد در حد سود. خرید با قیمت Bid بسته می‌شود و فروش با قیمت Ask، ولی چارت بر اساس Bid است؛
// برای همین در فروش قیمت چارت به TP می‌رسد ولی Ask نمی‌رسد و معامله از دم TP برمی‌گردد.
// روشن = TP به اندازه اسپرد لحظه‌ی ورود به نقطه ورود نزدیک‌تر می‌شود (فروش: بالاتر، خرید: پایین‌تر).
// پیشنهاد: فروش روشن، خرید خاموش (در خرید چارت و TP هر دو بر اساس Bid هستند).
input bool   InpTPSpreadBuy              = false;      // خرید: لحاظ اسپرد در حد سود
input bool   InpTPSpreadSell             = true;       // فروش: لحاظ اسپرد در حد سود
// وقتی سود به حد تعیین‌شده رسید استاپ روی نقطه ورود می‌رود (معامله «فری» می‌شود).
input bool   InpBEEnable                 = true;       // فعال‌سازی فری کردن (Break-even)
// سودی (بر حسب R) که فری شدن را فعال می‌کند. ۱.۰ یعنی ریسک به ریوارد ۱ به ۱.
input double InpBETriggerR               = 1.0;        // فری شدن در R
// استاپ را کمی داخل سود ببر به جای نقطه ورود دقیق (برای پوشش کمیسیون). ۰ = دقیقا نقطه ورود.
input double InpBELockPips               = 0.0;        // قفل چند پیپ سود هنگام فری (پیپ)
// درصدی از حجم که در سطح تعیین‌شده بسته می‌شود (۰ = غیرفعال). حجم معامله باید حداقل دو برابر مینیمم لات باشد.
input double InpPartialPct               = 0.0;        // درصد بستن پله‌ای (۰=خاموش)
// سودی (بر حسب R) که در آن بستن پله‌ای انجام می‌شود.
input double InpPartialAtR               = 1.0;        // بستن پله‌ای در R

//--------------------------------------------------------------------
// ۵. تریلینگ استاپ - فقط استاپ را نزدیک‌تر می‌کند، هرگز دورتر نمی‌کند
//--------------------------------------------------------------------
input group "=== ۵. تریلینگ استاپ ==="
// خاموش | فاصله ثابت پشت قیمت | پشت کمترین/بیشترین قیمت N کندل بسته‌شده قبلی.
input ENUM_TRAIL_MODE InpTrailMode       = TRAIL_FIXED_PIPS; // نوع تریلینگ
// تریلینگ فقط بعد از رسیدن سود به این مقدار R شروع می‌شود.
input double InpTrailStartR              = 1.0;        // شروع تریلینگ در R
// حالت فاصله ثابت: استاپ با همین فاصله دنبال قیمت می‌آید.
input double InpTrailDistPips            = 5.0;        // فاصله ثابت: فاصله از قیمت (پیپ)
// حالت فاصله ثابت: استاپ فقط وقتی جابه‌جا می‌شود که حداقل به این اندازه بهتر شود (کم کردن تعداد ویرایش‌ها).
input double InpTrailStepPips            = 0.5;        // فاصله ثابت: حداقل پله حرکت (پیپ)
// حالت کندلی: استاپ پشت کمترین Low (خرید) یا بیشترین High (فروش) این تعداد کندل بسته‌شده قرار می‌گیرد.
input int    InpTrailCandles             = 2;          // کندلی: تعداد کندل قبلی
// حالت کندلی: فاصله اضافه بعد از اکسترم کندل (در فروش اسپرد هم اضافه می‌شود).
input double InpTrailBufferPips          = 0.5;        // کندلی: بافر (پیپ)

//--------------------------------------------------------------------
// ۶. مدیریت ریسک
//--------------------------------------------------------------------
input group "=== ۶. مدیریت ریسک ==="
// روش تعیین حجم: درصد از حساب | مبلغ ثابت | لات ثابت.
// در حالت درصد و مبلغ، حجم از روی فاصله استاپ محاسبه می‌شود تا ریسک همه معاملات برابر باشد.
input ENUM_RISK_MODE InpRiskMode         = RISK_PERCENT; // روش ریسک
// درصد ریسک از کدام مقدار حساب حساب شود.
input ENUM_RISK_BASE InpRiskBase         = BASE_BALANCE; // مبنای درصد ریسک
// ریسک هر معامله بر حسب درصد (وقتی روش ریسک = درصد).
input double InpRiskPercent              = 1.0;        // درصد ریسک هر معامله
// ریسک هر معامله بر حسب واحد پول حساب (وقتی روش ریسک = مبلغ ثابت).
input double InpRiskMoney                = 10.0;       // مبلغ ریسک هر معامله
// حجم معامله وقتی روش ریسک = لات ثابت.
input double InpFixedLot                 = 0.01;       // لات ثابت
// سقف حجم معامله، مستقل از محاسبه ریسک.
input double InpMaxLot                   = 100.0;      // سقف مطلق لات
// اگر ریسک خواسته‌شده حجمی کمتر از مینیمم لات بروکر بدهد: خاموش = با مینیمم لات معامله کن (ریسک بیشتر از حد دلخواه)،
// روشن = معامله را رد کن.
input bool   InpSkipIfBelowMinLot        = false;      // رد کردن معامله اگر ریسک به مینیمم لات نرسد
// بیشترین تعداد معامله باز همزمان این ربات روی این نماد (برای بیشتر از ۱ حساب Hedging لازم است).
input int    InpMaxOpenTrades            = 3;          // حداکثر معامله همزمان
// روشن = با وجود خرید باز، فروش هم باز شود (و برعکس). خاموش = هر لحظه فقط یک جهت.
input bool   InpAllowOpposite            = true;       // اجازه معامله خلاف جهت همزمان
// وقتی ضرر امروز (بسته‌شده + شناور) به این درصد رسید تا آخر روز سرور معامله جدید باز نمی‌شود. ۰ = غیرفعال.
input double InpMaxDailyLossPct          = 0.0;        // توقف روزانه در ضرر ٪ (۰=خاموش)
// وقتی تعداد معاملات امروز (روز سرور) به این عدد رسید معامله جدید باز نمی‌شود. ۰ = غیرفعال.
input int    InpMaxDailyTrades           = 0;          // حداکثر تعداد معامله در روز (۰=خاموش)

//--------------------------------------------------------------------
// ۷. فیلتر زمانی - همه ساعت‌های زیر به وقت تهران است، نه وقت بروکر
//--------------------------------------------------------------------
input group "=== ۷. فیلتر زمانی (وقت تهران) ==="
// کلید اصلی. خاموش = ربات ۲۴ ساعته معامله می‌کند.
input bool   InpUseTimeFilter            = true;       // فعال‌سازی فیلتر زمانی
// اختلاف تهران با UTC بر حسب دقیقه. ۲۱۰ = ‎+۳:۳۰ (از ۱۴۰۱ ایران ساعت تابستانی ندارد).
input int    InpTehranOffsetMin          = 210;        // اختلاف تهران با UTC (دقیقه، ۲۱۰ = ‎+۳:۳۰)
// روش تشخیص اختلاف ساعت بروکر: خودکار از مقایسه ساعت سرور با GMT (فقط روی حساب زنده؛ تستر همیشه دستی است).
input ENUM_BROKER_TZ InpBrokerTZMode     = BTZ_MANUAL; // روش تشخیص ساعت بروکر
// دستی: ساعت سرور بروکر منهای GMT در زمستان (اکثر بروکرهای MT5 برابر ‎+۲). با ساعت‌های Tehran و Server روی پنل چارت تطبیق بده.
input double InpBrokerGMTOffset          = 2.0;        // دستی: اختلاف ساعت بروکر با GMT در زمستان (ساعت)
// دستی: سرور بروکر هنگام ساعت تابستانی آمریکا یک ساعت جلو می‌رود (بروکرهای ‎+۲/‎+۳).
input bool   InpBrokerUSDST              = true;       // دستی: بروکر با ساعت تابستانی آمریکا یک ساعت جلو می‌رود
// روزهای هفته. روزها بر اساس تقویم تهران حساب می‌شوند.
input bool   InpTradeSat                 = false;      // معامله در شنبه (روز تهران)
input bool   InpTradeSun                 = true;       // معامله در یکشنبه
input bool   InpTradeMon                 = true;       // معامله در دوشنبه
input bool   InpTradeTue                 = true;       // معامله در سه‌شنبه
input bool   InpTradeWed                 = true;       // معامله در چهارشنبه
input bool   InpTradeThu                 = true;       // معامله در پنجشنبه
input bool   InpTradeFri                 = true;       // معامله در جمعه
// روشن = فقط بین ساعت شروع و پایان (به وقت تهران، قالب HH:MM) معامله می‌شود. بازه شب‌گذر مثل ۲۲:۰۰ تا ۰۲:۰۰ هم کار می‌کند.
input bool   InpUseAllowWindow           = false;      // فقط داخل بازه مجاز معامله شود
input string InpAllowStart               = "11:00";    // شروع بازه مجاز (وقت تهران HH:MM)
input string InpAllowEnd                 = "23:00";    // پایان بازه مجاز (وقت تهران HH:MM)
// تا ۴ بازه «ممنوع» (وقت تهران، HH:MM). کاربرد: ساعت خبر یا ساعت کم‌نقدینگی و رول‌اور.
// بازه ممنوع همیشه بر بازه مجاز برتری دارد.
input bool   InpBlock1On                 = false;      // بازه ممنوع ۱ فعال
input string InpBlock1Start              = "00:00";    // ممنوع ۱: شروع (وقت تهران)
input string InpBlock1End                = "07:00";    // ممنوع ۱: پایان (وقت تهران)
input bool   InpBlock2On                 = false;      // بازه ممنوع ۲ فعال
input string InpBlock2Start              = "12:00";    // ممنوع ۲: شروع (وقت تهران)
input string InpBlock2End                = "13:00";    // ممنوع ۲: پایان (وقت تهران)
input bool   InpBlock3On                 = false;      // بازه ممنوع ۳ فعال
input string InpBlock3Start              = "17:30";    // ممنوع ۳: شروع (وقت تهران)
input string InpBlock3End                = "18:30";    // ممنوع ۳: پایان (وقت تهران)
input bool   InpBlock4On                 = false;      // بازه ممنوع ۴ فعال
input string InpBlock4Start              = "21:00";    // ممنوع ۴: شروع (وقت تهران)
input string InpBlock4End                = "22:00";    // ممنوع ۴: پایان (وقت تهران)
// روشن = با شروع زمان ممنوع یا خارج از بازه مجاز، معاملات باز بسته می‌شوند.
// خاموش = معاملات باز ادامه می‌دهند و مدیریت می‌شوند (فری و تریلینگ)؛ فقط ورود جدید متوقف می‌شود.
input bool   InpCloseOnBlocked           = false;      // بستن معاملات باز با شروع زمان ممنوع

//--------------------------------------------------------------------
// ۸. نمایش روی چارت / اسکن تاریخچه
//--------------------------------------------------------------------
input group "=== ۸. نمایش روی چارت / اسکن تاریخچه ==="
// پنل اطلاعات (بالا سمت چپ): ساعت‌ها، وضعیت سشن، اسپرد، معاملات باز، آمار زنده/تستر، آمار اسکن و دکمه‌ها.
input bool   InpShowPanel                = true;       // نمایش پنل اطلاعات
// رسم فلش ورود، خط‌چین استاپ/TP و خط نتیجه برای معاملات زنده و تستر ویژوال.
input bool   InpDrawTrades               = true;       // رسم معاملات روی چارت (زنده / تستر ویژوال)
// هنگام اتصال روی چارت زنده، استراتژی روی کندل‌های گذشته شبیه‌سازی می‌شود و همه ورودهای ممکن با نتیجه‌شان رسم می‌شوند.
input bool   InpScanHistory              = true;       // اسکن تاریخچه هنگام اتصال (چارت زنده)
// تعداد کندل گذشته که اسکن می‌شود (۳۰۰۰ کندل یک دقیقه‌ای تقریبا ۲ روز معاملاتی است).
input int    InpScanBars                 = 3000;       // تعداد کندل برای اسکن
// اسپردی که اسکنر برای کندل‌هایی که در تاریخچه اسپرد ندارند در نظر می‌گیرد.
input double InpFallbackSpreadPips       = 2.0;        // اسپرد جایگزین در اسکن (پیپ)
// ذخیره نتایج اسکن در MQL5/Files/FathiShadowFlip_scan_<نماد>.csv
input bool   InpExportScanCSV            = true;       // خروجی CSV از اسکن
// رنگ‌های رسم‌شده روی چارت.
input color  InpColWin                   = C'38,166,154';  // رنگ معامله برنده
input color  InpColLoss                  = C'239,83,80';   // رنگ معامله بازنده
input color  InpColBE                    = C'150,160,170'; // رنگ معامله فری (سر به سر)
input color  InpColBuy                   = C'66,165,245';  // رنگ فلش خرید
input color  InpColSell                  = C'255,167,38';  // رنگ فلش فروش

//--------------------------------------------------------------------
// ۹. عمومی
//--------------------------------------------------------------------
input group "=== ۹. عمومی ==="
// شناسه یکتای معاملات این ربات. اگر چند نسخه روی یک حساب اجرا می‌کنی برای هر کدام فرق بده.
input long   InpMagic                    = 20260101;   // مجیک نامبر
// متنی که روی همه سفارش‌ها نوشته می‌شود.
input string InpComment                  = "FathiSF";  // کامنت سفارش
// بیشترین لغزش قیمت مجاز هنگام ارسال سفارش بازار (پوینت).
input int    InpSlippage                 = 30;         // لغزش مجاز (پوینت)
// چاپ همه بازشدن‌ها و بسته‌شدن‌ها، بستن پله‌ای و خطاها در لاگ Experts.
input bool   InpVerbose                  = true;       // لاگ کامل

//--------------------------------------------------------------------
// ۱۰. فیلتر روند EMA - قابلیت اختیاری؛ پیش‌فرض خاموش و روی بقیه استراتژی اثری ندارد
//--------------------------------------------------------------------
input group "=== ۱۰. فیلتر روند EMA (اختیاری) ==="
// روشن = وقتی قیمت بالای EMA است فقط خرید (BUY) و وقتی پایین EMA است فقط فروش (SELL) باز می‌شود.
// خاموش = ربات دقیقا مثل قبل کار می‌کند. این فیلتر فقط ورود جدید را محدود می‌کند؛ مدیریت معاملات باز تغییری نمی‌کند.
input bool   InpUseEMAFilter             = false;      // فعال‌سازی فیلتر EMA
// دوره EMA.
input int    InpEMAPeriod                = 60;         // دوره EMA
// تایم فریمی که EMA روی آن حساب می‌شود (پیش‌فرض همان تایم فریم سیگنال).
input ENUM_TIMEFRAMES InpEMATF           = PERIOD_M1;  // تایم فریم EMA
// قیمتی که EMA از روی آن ساخته می‌شود.
input ENUM_APPLIED_PRICE InpEMAPrice     = PRICE_CLOSE; // قیمت مبنای EMA
// مقدار EMA از کدام کندل خوانده شود. ۱ = آخرین کندل بسته‌شده (ثابت و بدون تغییر در طول کندل)،
// ۰ = کندل در حال تشکیل (لحظه‌ای ولی ممکن است در طول کندل جابه‌جا شود).
input int    InpEMAShift                 = 1;          // کندل مرجع EMA (۱=بسته‌شده، ۰=لحظه‌ای)
// رسم خط EMA روی چارت (فقط وقتی فیلتر روشن باشد).
input bool   InpShowEMAOnChart           = true;       // نمایش EMA روی چارت

//+------------------------------------------------------------------+
//| GLOBALS                                                          |
//+------------------------------------------------------------------+
CTrade   g_trade;
double   g_pip = 0.0;
bool     g_tester = false;
bool     g_draw = true;

datetime g_buyBar = 0, g_sellBar = 0;
int      g_buyCnt = 0, g_sellCnt = 0;
int      g_emaH = INVALID_HANDLE;  // EMA indicator handle (optional trend filter)
string   g_emaChartName = "";      // name of the EMA drawn on the chart
datetime g_openBar = 0;          // candle on which the last trade was opened
bool     g_openBuy = false;      // direction of that trade

struct SWin { bool on; int s; int e; };
SWin     g_allow;
SWin     g_blk[4];
bool     g_day[7];              // index = day_of_week (0=Sunday)
string   g_reason = "";

ulong    g_tracked[];
int      g_trackTry[];

struct SStats
{
   int    n, w, l, be;
   double cum, gw, gl, peak, dd;
   void Reset() { n = 0; w = 0; l = 0; be = 0; cum = 0; gw = 0; gl = 0; peak = 0; dd = 0; }
   void Add(double r)
   {
      n++;
      if(r >= 0.15) w++; else if(r <= -0.15) l++; else be++;
      if(r > 0) gw += r; else gl += -r;
      cum += r;
      if(cum > peak) peak = cum;
      if(peak - cum > dd) dd = peak - cum;
   }
   double PF() { return gl > 0 ? gw / gl : (gw > 0 ? 99.0 : 0.0); }
   double WinRate() { return n > 0 ? 100.0 * w / n : 0.0; }
};
SStats g_live, g_scan;
bool   g_scanDone = false;
datetime g_lastBlockedClose = 0;

const string PFX_T = "FSB_T_";   // live / tester marks
const string PFX_S = "FSB_S_";   // scan marks
const string PFX_P = "FSB_P_";   // panel

//+------------------------------------------------------------------+
//| Helpers: pip / time                                              |
//+------------------------------------------------------------------+
double CalcPip()
{
   if(InpPipMode == PIP_CUSTOM && InpCustomPip > 0) return InpCustomPip;
   string s = _Symbol;
   StringToUpper(s);
   if(StringFind(s, "XAU") >= 0 || StringFind(s, "GOLD") >= 0) return 0.10;
   if(StringFind(s, "XAG") >= 0 || StringFind(s, "SILVER") >= 0) return 0.01;
   if(_Digits == 3 || _Digits == 5) return _Point * 10.0;
   return _Point;
}

int ParseHM(string s, int def)
{
   StringTrimLeft(s); StringTrimRight(s);
   string p[];
   if(StringSplit(s, ':', p) != 2) return def;
   int h = (int)StringToInteger(p[0]);
   int m = (int)StringToInteger(p[1]);
   if(h < 0 || h > 24 || m < 0 || m > 59) return def;
   return h * 60 + m;
}

bool InWin(int m, int s, int e)
{
   if(s == e) return true;
   if(s < e) return (m >= s && m < e);
   return (m >= s || m < e);
}

datetime Now() { return g_tester ? TimeCurrent() : TimeTradeServer(); }

bool IsUSDST(datetime t)
{
   MqlDateTime d; TimeToStruct(t, d);
   if(d.mon < 3 || d.mon > 11) return false;
   if(d.mon > 3 && d.mon < 11) return true;
   // day-of-week of the 1st of this month
   MqlDateTime f; f.year = d.year; f.mon = d.mon; f.day = 1; f.hour = 0; f.min = 0; f.sec = 0;
   TimeToStruct(StructToTime(f), f);
   int firstSun = 1 + (7 - f.day_of_week) % 7;
   if(d.mon == 3) return d.day >= firstSun + 7;   // DST starts 2nd Sunday of March
   return d.day < firstSun;                        // ends 1st Sunday of November
}

int BrokerOffsetSec(datetime t)
{
   if(InpBrokerTZMode == BTZ_AUTO && !g_tester)
   {
      long diff = (long)TimeTradeServer() - (long)TimeGMT();
      return (int)(MathRound((double)diff / 900.0) * 900.0);
   }
   int off = (int)MathRound(InpBrokerGMTOffset * 3600.0);
   if(InpBrokerUSDST && IsUSDST(t)) off += 3600;
   return off;
}

datetime TehranTime(datetime serverT)
{
   return serverT - BrokerOffsetSec(serverT) + InpTehranOffsetMin * 60;
}

// true if trading allowed at that server time (sets g_reason otherwise)
bool TimeAllowed(datetime serverT)
{
   g_reason = "";
   if(!InpUseTimeFilter) return true;
   datetime th = TehranTime(serverT);
   MqlDateTime d; TimeToStruct(th, d);
   if(!g_day[d.day_of_week]) { g_reason = "Day off"; return false; }
   int m = d.hour * 60 + d.min;
   if(g_allow.on && !InWin(m, g_allow.s, g_allow.e)) { g_reason = "Outside allowed window"; return false; }
   for(int i = 0; i < 4; i++)
      if(g_blk[i].on && InWin(m, g_blk[i].s, g_blk[i].e))
      { g_reason = "Blocked window " + IntegerToString(i + 1); return false; }
   return true;
}

//+------------------------------------------------------------------+
//| Helpers: GV storage for per-position data                        |
//+------------------------------------------------------------------+
string GVN(ulong id, string k) { return "FSB_" + IntegerToString((long)id) + "_" + k; }
void   GVSet(ulong id, string k, double v) { GlobalVariableSet(GVN(id, k), v); }
double GVGet(ulong id, string k) { string n = GVN(id, k); return GlobalVariableCheck(n) ? GlobalVariableGet(n) : 0.0; }
void   GVDel(ulong id) { GlobalVariableDel(GVN(id, "R")); GlobalVariableDel(GVN(id, "RM")); GlobalVariableDel(GVN(id, "PD")); GlobalVariableDel(GVN(id, "SH")); }

double SpreadPriceNow() { return SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID); }

double MinStopDist()
{
   long sl = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   long fz = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   return (double)MathMax(sl, fz) * _Point;
}

int CountMine(int &buys, int &sells)
{
   buys = 0; sells = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) buys++; else sells++;
   }
   return buys + sells;
}

//+------------------------------------------------------------------+
//| Lot sizing                                                       |
//+------------------------------------------------------------------+
double NormVol(double v)
{
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double mx = MathMin(SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX), InpMaxLot);
   if(step <= 0) step = 0.01;
   v = MathFloor(v / step + 1e-9) * step;
   v = MathMax(mn, MathMin(mx, v));
   int dg = (int)MathMax(0, MathRound(-MathLog10(step)));
   return NormalizeDouble(v, dg);
}

double LossPerLot(bool buy, double entry, double sl)
{
   double p = 0;
   if(OrderCalcProfit(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, entry, sl, p) && p < 0)
      return -p;
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tv <= 0) tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(ts <= 0 || tv <= 0) return 0;
   return MathAbs(entry - sl) / ts * tv;
}

double CalcLots(bool buy, double entry, double sl, double &riskMoney)
{
   double lpl = LossPerLot(buy, entry, sl);
   if(lpl <= 0) return 0;
   double lots;
   if(InpRiskMode == RISK_FIXED_LOT)
      lots = NormVol(InpFixedLot);
   else
   {
      double base = (InpRiskBase == BASE_EQUITY) ? AccountInfoDouble(ACCOUNT_EQUITY) : AccountInfoDouble(ACCOUNT_BALANCE);
      double want = (InpRiskMode == RISK_PERCENT) ? base * InpRiskPercent / 100.0 : InpRiskMoney;
      double raw = want / lpl;
      if(InpSkipIfBelowMinLot && raw < SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN))
      { if(InpVerbose) PrintFormat("Skip: risk %.2f needs %.4f lots < min lot", want, raw); return 0; }
      lots = NormVol(raw);
   }
   // margin check
   double mg = 0;
   if(OrderCalcMargin(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, lots, entry, mg) && mg > 0)
   {
      double fm = AccountInfoDouble(ACCOUNT_MARGIN_FREE) * 0.95;
      if(mg > fm)
      {
         lots = NormVol(lots * fm / mg);
         if(OrderCalcMargin(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, lots, entry, mg) && mg > fm)
         { if(InpVerbose) Print("Skip: not enough free margin"); return 0; }
      }
   }
   riskMoney = lots * lpl;
   return lots;
}

//+------------------------------------------------------------------+
//| Daily limits                                                     |
//+------------------------------------------------------------------+
bool DailyLimitHit(string &why)
{
   if(InpMaxDailyLossPct <= 0 && InpMaxDailyTrades <= 0) return false;
   datetime now = TimeCurrent();
   MqlDateTime d; TimeToStruct(now, d);
   d.hour = 0; d.min = 0; d.sec = 0;
   datetime day0 = StructToTime(d);
   if(!HistorySelect(day0, now + 60)) return false;
   double closed = 0; int cnt = 0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
   {
      ulong dt = HistoryDealGetTicket(i);
      if(dt == 0) continue;
      if(HistoryDealGetInteger(dt, DEAL_MAGIC) != InpMagic || HistoryDealGetString(dt, DEAL_SYMBOL) != _Symbol) continue;
      long en = HistoryDealGetInteger(dt, DEAL_ENTRY);
      if(en == DEAL_ENTRY_IN) cnt++;
      closed += HistoryDealGetDouble(dt, DEAL_PROFIT) + HistoryDealGetDouble(dt, DEAL_COMMISSION)
              + HistoryDealGetDouble(dt, DEAL_SWAP) + HistoryDealGetDouble(dt, DEAL_FEE);
   }
   if(InpMaxDailyTrades > 0 && cnt >= InpMaxDailyTrades) { why = "Daily trade limit"; return true; }
   if(InpMaxDailyLossPct > 0)
   {
      double fl = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong t = PositionGetTicket(i);
         if(t == 0) continue;
         if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
         fl += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      }
      double startBal = AccountInfoDouble(ACCOUNT_BALANCE) - closed;
      double loss = -(closed + fl);
      if(startBal > 0 && loss >= startBal * InpMaxDailyLossPct / 100.0) { why = "Daily loss limit"; return true; }
   }
   return false;
}

//+------------------------------------------------------------------+
//| Drawing                                                          |
//+------------------------------------------------------------------+
void SetObj(string name, ENUM_OBJECT type, datetime t1, double p1)
{
   if(ObjectFind(0, name) < 0) ObjectCreate(0, name, type, 0, t1, p1);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
}

void DrawArrow(string pfx, string key, bool buy, datetime t, double price, string tip)
{
   string n = pfx + "A_" + key;
   if(ObjectFind(0, n) < 0) ObjectCreate(0, n, OBJ_ARROW, 0, t, price);
   ObjectSetInteger(0, n, OBJPROP_ARROWCODE, buy ? 233 : 234);
   ObjectSetInteger(0, n, OBJPROP_COLOR, buy ? InpColBuy : InpColSell);
   ObjectSetInteger(0, n, OBJPROP_ANCHOR, buy ? ANCHOR_TOP : ANCHOR_BOTTOM);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   ObjectSetString(0, n, OBJPROP_TOOLTIP, tip);
}

void DrawDash(string pfx, string tag, string key, datetime t, double price, color c)
{
   string n = pfx + tag + "_" + key;
   datetime t2 = t + PeriodSeconds(InpSignalTF) * 3;
   if(ObjectFind(0, n) < 0) ObjectCreate(0, n, OBJ_TREND, 0, t, price, t2, price);
   else
   {
      ObjectSetInteger(0, n, OBJPROP_TIME, 0, t);  ObjectSetDouble(0, n, OBJPROP_PRICE, 0, price);
      ObjectSetInteger(0, n, OBJPROP_TIME, 1, t2); ObjectSetDouble(0, n, OBJPROP_PRICE, 1, price);
   }
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_STYLE, STYLE_DOT);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
}

void DrawResult(string pfx, string key, datetime t0, double entry, datetime t1, double exitP, double R, bool closed, string tip)
{
   color c = !closed ? InpColBE : (R >= 0.15 ? InpColWin : (R <= -0.15 ? InpColLoss : InpColBE));
   string n = pfx + "L_" + key;
   if(ObjectFind(0, n) >= 0) ObjectDelete(0, n);
   ObjectCreate(0, n, OBJ_TREND, 0, t0, entry, t1, exitP);
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_STYLE, closed ? STYLE_SOLID : STYLE_DASH);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   ObjectSetString(0, n, OBJPROP_TOOLTIP, tip);

   string tn = pfx + "X_" + key;
   if(ObjectFind(0, tn) >= 0) ObjectDelete(0, tn);
   ObjectCreate(0, tn, OBJ_TEXT, 0, t1, exitP);
   ObjectSetString(0, tn, OBJPROP_TEXT, (closed ? "" : "open ") + StringFormat("%+.2fR", R));
   ObjectSetString(0, tn, OBJPROP_FONT, "Segoe UI Semibold");
   ObjectSetInteger(0, tn, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, tn, OBJPROP_COLOR, c);
   ObjectSetInteger(0, tn, OBJPROP_ANCHOR, ANCHOR_LEFT);
   ObjectSetInteger(0, tn, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, tn, OBJPROP_HIDDEN, true);
   ObjectSetString(0, tn, OBJPROP_TOOLTIP, tip);
}

void ClearMarks(string pfx) { ObjectsDeleteAll(0, pfx); ChartRedraw(); }

//+------------------------------------------------------------------+
//| Panel                                                            |
//+------------------------------------------------------------------+
void PanelLabel(int idx, string text, color c)
{
   string n = PFX_P + "R" + IntegerToString(idx);
   if(ObjectFind(0, n) < 0)
   {
      ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_XDISTANCE, 16);
      ObjectSetInteger(0, n, OBJPROP_YDISTANCE, 30 + idx * 16);
      ObjectSetString(0, n, OBJPROP_FONT, "Consolas");
      ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 9);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   }
   ObjectSetString(0, n, OBJPROP_TEXT, text);
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
}

void PanelButton(string name, string text, int x, int y, int w)
{
   string n = PFX_P + name;
   if(ObjectFind(0, n) < 0)
   {
      ObjectCreate(0, n, OBJ_BUTTON, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x);
      ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
      ObjectSetInteger(0, n, OBJPROP_XSIZE, w);
      ObjectSetInteger(0, n, OBJPROP_YSIZE, 22);
      ObjectSetString(0, n, OBJPROP_FONT, "Segoe UI");
      ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 8);
      ObjectSetInteger(0, n, OBJPROP_COLOR, clrWhite);
      ObjectSetInteger(0, n, OBJPROP_BGCOLOR, C'44,52,66');
      ObjectSetInteger(0, n, OBJPROP_BORDER_COLOR, C'70,80,98');
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   }
   ObjectSetString(0, n, OBJPROP_TEXT, text);
}

string StatLine(SStats &s)
{
   return StringFormat("N:%d W:%d L:%d BE:%d  Win:%.0f%%", s.n, s.w, s.l, s.be, s.WinRate());
}
string StatLine2(SStats &s)
{
   return StringFormat("Net:%+.2fR PF:%.2f MaxDD:%.2fR", s.cum, s.PF(), s.dd);
}

void UpdatePanel()
{
   if(!g_draw || !InpShowPanel) return;
   string bg = PFX_P + "BG";
   if(ObjectFind(0, bg) < 0)
   {
      ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, 8);
      ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, 22);
      ObjectSetInteger(0, bg, OBJPROP_XSIZE, 318);
      ObjectSetInteger(0, bg, OBJPROP_YSIZE, 256);
      ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'18,22,30');
      ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, bg, OBJPROP_COLOR, C'70,80,98');
      ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);
   }
   datetime nowS = Now();
   datetime th = TehranTime(nowS);
   bool ok = TimeAllowed(nowS);
   string reason = g_reason;
   int b, s; int open = CountMine(b, s);
   double spPips = g_pip > 0 ? SpreadPriceNow() / g_pip : 0;
   color cTxt = C'210,216,226', cDim = C'130,140,155', cHead = C'255,213,79';

   PanelLabel(0, "FATHI SHADOW-FLIP  " + EnumToString(InpSignalTF), cHead);
   PanelLabel(1, "Tehran " + TimeToString(th, TIME_MINUTES) + "  | Server " + TimeToString(nowS, TIME_MINUTES), cTxt);
   PanelLabel(2, ok ? "Session: ACTIVE" : "Session: OFF (" + reason + ")", ok ? InpColWin : InpColLoss);
   PanelLabel(3, StringFormat("Spread %.1fp  Open %d/%d (B%d S%d)", spPips, open, InpMaxOpenTrades, b, s), cTxt);
   string rk = InpRiskMode == RISK_PERCENT ? StringFormat("%.2f%%", InpRiskPercent)
             : (InpRiskMode == RISK_MONEY ? StringFormat("$%.2f", InpRiskMoney) : StringFormat("%.2f lot", InpFixedLot));
   PanelLabel(4, "Risk " + rk + "  TP " + (InpTPRR > 0 ? StringFormat("%.1fR", InpTPRR) : "none") +
                 "  BE " + (InpBEEnable ? StringFormat("%.1fR", InpBETriggerR) : "off"), cDim);
   PanelLabel(5, "--- Live / Tester ---", cHead);
   PanelLabel(6, StatLine(g_live), cTxt);
   PanelLabel(7, StatLine2(g_live), g_live.cum >= 0 ? InpColWin : InpColLoss);
   PanelLabel(8, "--- History scan (" + IntegerToString(InpScanBars) + " bars) ---", cHead);
   if(g_scanDone)
   {
      PanelLabel(9, StatLine(g_scan), cTxt);
      PanelLabel(10, StatLine2(g_scan), g_scan.cum >= 0 ? InpColWin : InpColLoss);
   }
   else
   {
      PanelLabel(9, "not scanned", cDim);
      PanelLabel(10, "", cDim);
   }
   if(InpUseEMAFilter)
   {
      double ev; MqlTick pt;
      if(EMAValue(0, ev) && SymbolInfoTick(_Symbol, pt))
         PanelLabel(11, StringFormat("EMA%d %.2f -> %s only", InpEMAPeriod, ev, pt.bid > ev ? "BUY" : "SELL"),
                    pt.bid > ev ? InpColBuy : InpColSell);
      else
         PanelLabel(11, "EMA filter: waiting for data", cDim);
   }
   else
      PanelLabel(11, "EMA filter: off", cDim);
   PanelButton("BTN_SCAN", "Rescan history", 16, 224, 140);
   PanelButton("BTN_CLR", "Clear marks", 164, 224, 140);
}

void RemovePanel() { ObjectsDeleteAll(0, PFX_P); }

//+------------------------------------------------------------------+
//| Position tracking / finalizing (stats + drawing)                 |
//+------------------------------------------------------------------+
void Track(ulong id)
{
   for(int i = 0; i < ArraySize(g_tracked); i++) if(g_tracked[i] == id) return;
   int n = ArraySize(g_tracked);
   ArrayResize(g_tracked, n + 1); ArrayResize(g_trackTry, n + 1);
   g_tracked[n] = id; g_trackTry[n] = 0;
}

void Untrack(int idx)
{
   int n = ArraySize(g_tracked);
   for(int i = idx; i < n - 1; i++) { g_tracked[i] = g_tracked[i + 1]; g_trackTry[i] = g_trackTry[i + 1]; }
   ArrayResize(g_tracked, n - 1); ArrayResize(g_trackTry, n - 1);
}

bool Finalize(ulong id)
{
   if(!HistorySelectByPosition(id)) return false;
   double total = 0, openP = 0, exitP = 0;
   datetime openT = 0, exitT = 0;
   bool isBuy = true, haveOut = false;
   for(int i = 0; i < HistoryDealsTotal(); i++)
   {
      ulong dt = HistoryDealGetTicket(i);
      if(dt == 0) continue;
      total += HistoryDealGetDouble(dt, DEAL_PROFIT) + HistoryDealGetDouble(dt, DEAL_COMMISSION)
             + HistoryDealGetDouble(dt, DEAL_SWAP) + HistoryDealGetDouble(dt, DEAL_FEE);
      long en = HistoryDealGetInteger(dt, DEAL_ENTRY);
      if(en == DEAL_ENTRY_IN)
      {
         openP = HistoryDealGetDouble(dt, DEAL_PRICE);
         openT = (datetime)HistoryDealGetInteger(dt, DEAL_TIME);
         isBuy = (HistoryDealGetInteger(dt, DEAL_TYPE) == DEAL_TYPE_BUY);
      }
      else if(en == DEAL_ENTRY_OUT || en == DEAL_ENTRY_OUT_BY || en == DEAL_ENTRY_INOUT)
      {
         exitP = HistoryDealGetDouble(dt, DEAL_PRICE);
         exitT = (datetime)HistoryDealGetInteger(dt, DEAL_TIME);
         haveOut = true;
      }
   }
   if(!haveOut || openT == 0) return false;
   double rm = GVGet(id, "RM");
   double R = rm > 0 ? total / rm : 0.0;
   double shadow = GVGet(id, "SH");
   g_live.Add(R);
   string key = IntegerToString((long)id);
   string tip = StringFormat("%s shadow %.1fp | %+.2fR | %+.2f", isBuy ? "BUY" : "SELL", shadow, R, total);
   if(g_draw && InpDrawTrades)
   {
      DrawArrow(PFX_T, key, isBuy, openT, openP, tip);
      DrawResult(PFX_T, key, openT, openP, exitT, exitP, R, true, tip);
   }
   if(InpVerbose) PrintFormat("Closed #%I64u %s  %+.2fR  %+.2f", id, isBuy ? "BUY" : "SELL", R, total);
   GVDel(id);
   return true;
}

void CheckClosed()
{
   for(int i = ArraySize(g_tracked) - 1; i >= 0; i--)
   {
      if(PositionSelectByTicket(g_tracked[i])) continue;   // still open
      if(Finalize(g_tracked[i])) { Untrack(i); }
      else if(++g_trackTry[i] > 50) Untrack(i);
   }
}

//+------------------------------------------------------------------+
//| Take-profit price (optionally pulled towards entry by the spread)|
//+------------------------------------------------------------------+
// BUY closes on BID, SELL closes on ASK. A SELL target that is only touched by the
// (bid based) chart price is never reached by ASK, so the TP can be moved closer
// to the entry by the current spread. Controlled per direction by inputs.
double TPPrice(bool buy, double entry, double risk, double spread)
{
   if(InpTPRR <= 0) return 0.0;
   double tp = buy ? entry + InpTPRR * risk : entry - InpTPRR * risk;
   bool useSpread = buy ? InpTPSpreadBuy : InpTPSpreadSell;
   if(useSpread)
   {
      double shifted = buy ? tp - spread : tp + spread;
      // never let the shift put the TP on the wrong side of the entry
      if(buy ? shifted > entry : shifted < entry) tp = shifted;
   }
   return tp;
}

//+------------------------------------------------------------------+
//| Optional EMA trend filter                                        |
//+------------------------------------------------------------------+
// t = 0 -> live (shift counted from the current bar); t > 0 -> value as it was when
// the candle opened at time t (used by the history scanner).
bool EMAValue(datetime t, double &v)
{
   if(g_emaH == INVALID_HANDLE) return false;
   int shift = InpEMAShift;
   if(t > 0)
   {
      int b = iBarShift(_Symbol, InpEMATF, t, false);
      if(b < 0) return false;
      shift += b;
   }
   double buf[1];
   if(CopyBuffer(g_emaH, 0, shift, 1, buf) != 1) return false;
   if(buf[0] == EMPTY_VALUE || buf[0] <= 0) return false;
   v = buf[0];
   return true;
}

// BUY only above the EMA, SELL only below it. Filter off -> always true.
bool EMAAllows(bool buy, double price, datetime t)
{
   if(!InpUseEMAFilter) return true;
   double v;
   if(!EMAValue(t, v)) return false;   // no EMA data yet -> do not trade
   return buy ? price > v : price < v;
}

//+------------------------------------------------------------------+
//| Open a trade                                                     |
//+------------------------------------------------------------------+
bool TryOpen(bool buy, double barLow, double barHigh, double shadowPips, datetime barTime)
{
   // a trade already opened on this candle in the other direction -> do not trade the colour flip back
   if(InpBlockOppositeSameCandle && g_openBar == barTime && g_openBuy != buy) return false;
   // optional: previous closed candle must have the trade's colour (green for BUY, red for SELL)
   if(InpRequirePrevSameColor)
   {
      int sh = iBarShift(_Symbol, InpSignalTF, barTime, false);
      if(sh < 0) return false;
      double po = iOpen(_Symbol, InpSignalTF, sh + 1), pc = iClose(_Symbol, InpSignalTF, sh + 1);
      if(po <= 0 || pc <= 0) return false;
      if(buy ? !(pc > po) : !(pc < po)) return false;
   }
   datetime now = Now();
   if(!TimeAllowed(now)) return false;
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk)) return false;
   double spread = tk.ask - tk.bid;
   if(InpMaxSpreadPips > 0 && spread / g_pip > InpMaxSpreadPips) return false;
   if(!EMAAllows(buy, tk.bid, 0)) return false;   // optional EMA trend filter

   int b, s; int open = CountMine(b, s);
   if(open >= InpMaxOpenTrades) return false;
   if(!InpAllowOpposite && ((buy && s > 0) || (!buy && b > 0))) return false;
   string why;
   if(DailyLimitHit(why)) return false;

   // from here the signal is consumed for this candle
   if(buy) g_buyCnt++; else g_sellCnt++;

   double buf = InpSLBufferPips * g_pip;
   double sl = buy ? barLow - buf : barHigh + buf + (InpSellAddSpread ? spread : 0.0);
   double entry = buy ? tk.ask : tk.bid;
   double md = MinStopDist();
   if(buy  && tk.bid - sl < md) sl = tk.bid - md;
   if(!buy && sl - tk.ask < md) sl = tk.ask + md;
   sl = NormalizeDouble(sl, _Digits);
   double risk = buy ? entry - sl : sl - entry;
   if(risk <= 0) return false;

   double tp = 0;
   if(InpTPRR > 0)
   {
      tp = NormalizeDouble(TPPrice(buy, entry, risk, spread), _Digits);
      // respect broker minimum distance for the take profit
      if(buy  && tp - tk.bid < md) tp = NormalizeDouble(tk.bid + md, _Digits);
      if(!buy && tk.ask - tp < md) tp = NormalizeDouble(tk.ask - md, _Digits);
   }

   double riskMoney = 0;
   double lots = CalcLots(buy, entry, sl, riskMoney);
   if(lots <= 0) return false;

   bool ok = buy ? g_trade.Buy(lots, _Symbol, 0, sl, tp, InpComment)
                 : g_trade.Sell(lots, _Symbol, 0, sl, tp, InpComment);
   if(!ok)
   {
      PrintFormat("Order failed: %d %s", g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
      return false;
   }
   ulong id = 0;
   ulong deal = g_trade.ResultDeal();
   if(deal > 0 && HistoryDealSelect(deal)) id = (ulong)HistoryDealGetInteger(deal, DEAL_POSITION_ID);
   if(id == 0) id = g_trade.ResultOrder();

   double openP = entry;
   if(PositionSelectByTicket(id)) openP = PositionGetDouble(POSITION_PRICE_OPEN);
   double realR = MathAbs(openP - sl);
   GVSet(id, "R", realR);
   GVSet(id, "RM", riskMoney);
   GVSet(id, "SH", shadowPips);
   Track(id);
   g_openBar = barTime; g_openBuy = buy;

   if(InpVerbose)
      PrintFormat("%s #%I64u lots=%.2f entry=%.*f SL=%.*f TP=%.*f shadow=%.1fp spread=%.1fp risk=%.2f Tehran=%s",
                  buy ? "BUY" : "SELL", id, lots, _Digits, openP, _Digits, sl, _Digits, tp,
                  shadowPips, spread / g_pip, riskMoney, TimeToString(TehranTime(now), TIME_MINUTES));
   if(g_draw && InpDrawTrades)
   {
      string key = IntegerToString((long)id);
      DrawArrow(PFX_T, key, buy, TimeCurrent(), openP, StringFormat("%s shadow %.1fp", buy ? "BUY" : "SELL", shadowPips));
      DrawDash(PFX_T, "SL", key, TimeCurrent(), sl, InpColLoss);
      if(tp > 0) DrawDash(PFX_T, "TP", key, TimeCurrent(), tp, InpColWin);
   }
   return true;
}

void CheckSignals()
{
   datetime bt = iTime(_Symbol, InpSignalTF, 0);
   if(bt == 0) return;
   double op = iOpen(_Symbol, InpSignalTF, 0);
   double hi = iHigh(_Symbol, InpSignalTF, 0);
   double lo = iLow(_Symbol, InpSignalTF, 0);
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk)) return;
   double conf = InpFlipConfirmPips * g_pip;
   double maxDist = InpMaxEntryDistPips * g_pip;
   if(bt != g_buyBar)  { g_buyBar = bt;  g_buyCnt = 0; }
   if(bt != g_sellBar) { g_sellBar = bt; g_sellCnt = 0; }

   // BUY : shadow below the open, then price flips back above the open (red -> green)
   if(InpEnableBuy && g_buyCnt < InpMaxTradesPerCandle && tk.bid > op + conf)
   {
      double sh = (op - lo) / g_pip;
      bool inRange = (sh >= InpMinShadowPips - 1e-6 && sh <= InpMaxShadowPips + 1e-6);
      bool near = (InpMaxEntryDistPips <= 0) || (tk.bid - (op + conf) <= maxDist);
      if(inRange && near) TryOpen(true, lo, hi, sh, bt);
   }
   // SELL: shadow above the open, then price flips back below the open (green -> red)
   if(InpEnableSell && g_sellCnt < InpMaxTradesPerCandle && tk.bid < op - conf)
   {
      double sh = (hi - op) / g_pip;
      bool inRange = (sh >= InpMinShadowPips - 1e-6 && sh <= InpMaxShadowPips + 1e-6);
      bool near = (InpMaxEntryDistPips <= 0) || ((op - conf) - tk.bid <= maxDist);
      if(inRange && near) TryOpen(false, lo, hi, sh, bt);
   }
}

//+------------------------------------------------------------------+
//| Position management: partial, break-even, trailing               |
//+------------------------------------------------------------------+
void ManagePositions()
{
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk)) return;
   double md = MinStopDist();
   double pt = _Point;
   double spread = tk.ask - tk.bid;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      bool buy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      ulong id = (ulong)PositionGetInteger(POSITION_IDENTIFIER);
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl = PositionGetDouble(POSITION_SL);
      double tp = PositionGetDouble(POSITION_TP);
      double vol = PositionGetDouble(POSITION_VOLUME);

      double R = GVGet(id, "R");
      if(R <= 0 && sl > 0) { double dd = buy ? open - sl : sl - open; if(dd > 0) R = dd; }
      if(R <= 0) continue;

      double profitDist = buy ? tk.bid - open : open - tk.ask;
      double rm = profitDist / R;

      // --- partial close
      if(InpPartialPct > 0 && rm >= InpPartialAtR && GVGet(id, "PD") == 0)
      {
         GVSet(id, "PD", 1);
         double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
         double mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
         double pv = MathFloor(vol * InpPartialPct / 100.0 / step + 1e-9) * step;
         if(pv >= mn && vol - pv >= mn)
         {
            if(g_trade.PositionClosePartial(t, NormalizeDouble(pv, 2)) && InpVerbose)
               PrintFormat("Partial close #%I64u %.2f lots at %.2fR", id, pv, rm);
            if(!PositionSelectByTicket(t)) continue;
            sl = PositionGetDouble(POSITION_SL);
         }
      }

      double best = 0; bool have = false;

      // --- break-even
      if(InpBEEnable && rm >= InpBETriggerR)
      {
         double be = NormalizeDouble(buy ? open + InpBELockPips * g_pip : open - InpBELockPips * g_pip, _Digits);
         bool valid = buy ? (be < tk.bid - md) : (be > tk.ask + md);
         bool better = (sl == 0) || (buy ? be > sl + pt * 0.5 : be < sl - pt * 0.5);
         if(valid && better) { best = be; have = true; }
      }

      // --- trailing
      if(InpTrailMode != TRAIL_OFF && rm >= InpTrailStartR)
      {
         double cand = 0; bool cv = false;
         if(InpTrailMode == TRAIL_FIXED_PIPS)
         {
            cand = buy ? tk.bid - InpTrailDistPips * g_pip : tk.ask + InpTrailDistPips * g_pip;
            double stp = InpTrailStepPips * g_pip;
            cv = (sl == 0) || (buy ? cand > sl + stp : cand < sl - stp);
         }
         else
         {
            int n = MathMax(1, InpTrailCandles);
            if(buy)
            {
               int ix = iLowest(_Symbol, InpSignalTF, MODE_LOW, n, 1);
               if(ix >= 0) { cand = iLow(_Symbol, InpSignalTF, ix) - InpTrailBufferPips * g_pip; cv = (sl == 0 || cand > sl + pt * 0.5); }
            }
            else
            {
               int ix = iHighest(_Symbol, InpSignalTF, MODE_HIGH, n, 1);
               if(ix >= 0) { cand = iHigh(_Symbol, InpSignalTF, ix) + InpTrailBufferPips * g_pip + spread; cv = (sl == 0 || cand < sl - pt * 0.5); }
            }
         }
         cand = NormalizeDouble(cand, _Digits);
         if(cv && (buy ? cand < tk.bid - md : cand > tk.ask + md))
         {
            if(!have || (buy ? cand > best : cand < best)) { best = cand; have = true; }
         }
      }

      if(have)
      {
         if(g_trade.PositionModify(t, best, tp))
         {
            if(g_draw && InpDrawTrades) DrawDash(PFX_T, "TS", IntegerToString((long)id), TimeCurrent(), best, InpColBE);
         }
      }
   }
}

//+------------------------------------------------------------------+
//| History scanner (M1 OHLC approximation)                          |
//+------------------------------------------------------------------+
double SpreadOf(const MqlRates &r)
{
   double s = (double)r.spread * _Point;
   if(s <= 0) s = InpFallbackSpreadPips * g_pip;
   return s;
}

// returns exit info; closed=false -> still open at end of data
void SimulateTrade(const MqlRates &r[], int n, int i, bool buy, double entry, double sl0, double risk,
                   datetime &tExit, double &exitPrice, double &Rtot, bool &closed)
{
   double tp = TPPrice(buy, entry, risk, SpreadOf(r[i]));
   double cur = sl0, lock = InpBELockPips * g_pip;
   bool beDone = false, partDone = false;
   double rem = 1.0, banked = 0.0;
   closed = false; tExit = r[n - 1].time; exitPrice = r[n - 1].close; Rtot = 0;

   for(int j = i + 1; j < n; j++)
   {
      double sp = SpreadOf(r[j]);
      double hi = r[j].high, lo = r[j].low, op = r[j].open;
      double ex = 0; bool hit = false;
      if(buy)
      {
         if(op <= cur)                    { ex = op;  hit = true; }
         else if(lo <= cur)               { ex = cur; hit = true; }
         else if(tp > 0 && hi >= tp)      { ex = tp;  hit = true; }
      }
      else
      {
         if(op + sp >= cur)               { ex = op + sp; hit = true; }
         else if(hi + sp >= cur)          { ex = cur;     hit = true; }
         else if(tp > 0 && lo + sp <= tp) { ex = tp;      hit = true; }
      }
      if(hit)
      {
         double rx = buy ? (ex - entry) / risk : (entry - ex) / risk;
         Rtot = banked + rem * rx; tExit = r[j].time; exitPrice = ex; closed = true;
         return;
      }
      double fav = buy ? (hi - entry) / risk : (entry - (lo + sp)) / risk;
      if(InpPartialPct > 0 && !partDone && fav >= InpPartialAtR)
      { banked += InpPartialPct / 100.0 * InpPartialAtR; rem -= InpPartialPct / 100.0; partDone = true; }
      if(InpBEEnable && !beDone && fav >= InpBETriggerR)
      {
         double be = buy ? entry + lock : entry - lock;
         cur = buy ? MathMax(cur, be) : MathMin(cur, be);
         beDone = true;
      }
      if(InpTrailMode != TRAIL_OFF && fav >= InpTrailStartR)
      {
         double cand;
         if(InpTrailMode == TRAIL_FIXED_PIPS)
         {
            double stp = InpTrailStepPips * g_pip;
            if(buy) { cand = hi - InpTrailDistPips * g_pip;      if(cand > cur + stp) cur = cand; }
            else    { cand = lo + sp + InpTrailDistPips * g_pip; if(cand < cur - stp) cur = cand; }
         }
         else
         {
            int nn = MathMax(1, InpTrailCandles);
            if(j - nn + 1 >= 0)
            {
               if(buy)
               {
                  double m = r[j].low;
                  for(int k = j - nn + 1; k <= j; k++) m = MathMin(m, r[k].low);
                  cand = m - InpTrailBufferPips * g_pip; if(cand > cur) cur = cand;
               }
               else
               {
                  double m = r[j].high;
                  for(int k = j - nn + 1; k <= j; k++) m = MathMax(m, r[k].high);
                  cand = m + InpTrailBufferPips * g_pip + sp; if(cand < cur) cur = cand;
               }
            }
         }
      }
   }
   // not finished: mark-to-market at last close
   double last = r[n - 1].close;
   double rx = buy ? (last - entry) / risk : (entry - (last + SpreadOf(r[n - 1]))) / risk;
   Rtot = banked + rem * rx;
}

void ScanHistory()
{
   if(!g_draw) return;
   ClearMarks(PFX_S);
   g_scan.Reset();
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int n = CopyRates(_Symbol, InpSignalTF, 0, InpScanBars + 10, r);
   if(n < 50) { Print("Scan: not enough bars (", n, ")"); return; }

   int fh = INVALID_HANDLE;
   if(InpExportScanCSV)
   {
      fh = FileOpen("FathiShadowFlip_scan_" + _Symbol + ".csv", FILE_WRITE | FILE_CSV | FILE_ANSI, ',');
      if(fh != INVALID_HANDLE)
         FileWrite(fh, "BarTimeServer", "BarTimeTehran", "Dir", "ShadowPips", "Entry", "SL", "ExitTime", "ExitPrice", "R", "Closed");
   }

   datetime exits[]; bool dirs[]; int acc = 0;
   double conf = InpFlipConfirmPips * g_pip;
   int drawn = 0;
   for(int i = 0; i < n - 1; i++)
   {
      double op = r[i].open, hi = r[i].high, lo = r[i].low, cl = r[i].close;
      bool buy; double sh;
      if(InpEnableBuy && cl > op + conf)        { buy = true;  sh = (op - lo) / g_pip; }
      else if(InpEnableSell && cl < op - conf)  { buy = false; sh = (hi - op) / g_pip; }
      else continue;
      if(sh < InpMinShadowPips - 1e-6 || sh > InpMaxShadowPips + 1e-6) continue;
      if(!TimeAllowed(r[i].time)) continue;
      double sp = SpreadOf(r[i]);
      if(InpMaxSpreadPips > 0 && sp / g_pip > InpMaxSpreadPips) continue;

      int openCnt = 0, oppCnt = 0;
      for(int k = 0; k < acc; k++) if(exits[k] > r[i].time) { openCnt++; if(dirs[k] != buy) oppCnt++; }
      if(openCnt >= InpMaxOpenTrades) continue;
      if(!InpAllowOpposite && oppCnt > 0) continue;

      double bidAt = buy ? op + conf : op - conf;
      if(!EMAAllows(buy, bidAt, r[i].time)) continue;   // optional EMA trend filter
      if(InpRequirePrevSameColor)                        // optional previous-candle colour filter
      {
         if(i == 0) continue;
         if(buy ? !(r[i - 1].close > r[i - 1].open) : !(r[i - 1].close < r[i - 1].open)) continue;
      }
      double entry = buy ? bidAt + sp : bidAt;
      double sl = buy ? lo - InpSLBufferPips * g_pip : hi + InpSLBufferPips * g_pip + (InpSellAddSpread ? sp : 0.0);
      double risk = buy ? entry - sl : sl - entry;
      if(risk <= 0) continue;

      datetime tx; double px, R; bool closed;
      SimulateTrade(r, n, i, buy, entry, sl, risk, tx, px, R, closed);
      ArrayResize(exits, acc + 1); ArrayResize(dirs, acc + 1);
      exits[acc] = tx; dirs[acc] = buy; acc++;
      if(closed) g_scan.Add(R);

      string key = IntegerToString(drawn++);
      string tip = StringFormat("%s  shadow %.1fp  risk %.1fp  %+.2fR  Tehran %s", buy ? "BUY" : "SELL", sh, risk / g_pip, R,
                                TimeToString(TehranTime(r[i].time), TIME_DATE | TIME_MINUTES));
      DrawArrow(PFX_S, key, buy, r[i].time, entry, tip);
      DrawDash(PFX_S, "SL", key, r[i].time, sl, InpColLoss);
      DrawResult(PFX_S, key, r[i].time, entry, tx, px, R, closed, tip);
      if(fh != INVALID_HANDLE)
         FileWrite(fh, TimeToString(r[i].time, TIME_DATE | TIME_MINUTES), TimeToString(TehranTime(r[i].time), TIME_DATE | TIME_MINUTES),
                   buy ? "BUY" : "SELL", DoubleToString(sh, 1), DoubleToString(entry, _Digits), DoubleToString(sl, _Digits),
                   TimeToString(tx, TIME_DATE | TIME_MINUTES), DoubleToString(px, _Digits), DoubleToString(R, 2), closed ? "1" : "0");
   }
   if(fh != INVALID_HANDLE) FileClose(fh);
   g_scanDone = true;
   PrintFormat("Scan done: %d trades | win %.0f%% | net %+.2fR | PF %.2f | maxDD %.2fR (M1 OHLC approximation, SL-first on ambiguous bars)",
               g_scan.n, g_scan.WinRate(), g_scan.cum, g_scan.PF(), g_scan.dd);
   UpdatePanel();
   ChartRedraw();
}

//+------------------------------------------------------------------+
//| Close all on blocked time                                        |
//+------------------------------------------------------------------+
void CloseAllMine()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      g_trade.PositionClose(t);
   }
}

//+------------------------------------------------------------------+
//| Events                                                           |
//+------------------------------------------------------------------+
int OnInit()
{
   g_tester = (bool)MQLInfoInteger(MQL_TESTER);
   g_draw = !g_tester || (bool)MQLInfoInteger(MQL_VISUAL_MODE);
   g_pip = CalcPip();
   if(g_pip <= 0) { Print("Invalid pip size"); return INIT_FAILED; }

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints(InpSlippage);
   g_trade.SetTypeFillingBySymbol(_Symbol);

   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING && InpMaxOpenTrades > 1)
      Print("WARNING: account is not hedging - multiple simultaneous trades will merge into one position.");

   g_allow.on = InpUseAllowWindow; g_allow.s = ParseHM(InpAllowStart, 0); g_allow.e = ParseHM(InpAllowEnd, 1440);
   bool bo[4]; string bs[4], be[4];
   bo[0] = InpBlock1On; bs[0] = InpBlock1Start; be[0] = InpBlock1End;
   bo[1] = InpBlock2On; bs[1] = InpBlock2Start; be[1] = InpBlock2End;
   bo[2] = InpBlock3On; bs[2] = InpBlock3Start; be[2] = InpBlock3End;
   bo[3] = InpBlock4On; bs[3] = InpBlock4Start; be[3] = InpBlock4End;
   for(int i = 0; i < 4; i++) { g_blk[i].on = bo[i]; g_blk[i].s = ParseHM(bs[i], 0); g_blk[i].e = ParseHM(be[i], 0); }
   g_day[0] = InpTradeSun; g_day[1] = InpTradeMon; g_day[2] = InpTradeTue; g_day[3] = InpTradeWed;
   g_day[4] = InpTradeThu; g_day[5] = InpTradeFri; g_day[6] = InpTradeSat;

   g_live.Reset(); g_scan.Reset(); g_scanDone = false;
   ArrayResize(g_tracked, 0); ArrayResize(g_trackTry, 0);
   if(g_tester) GlobalVariablesDeleteAll("FSB_");

   // re-attach to positions opened before a restart
   for(int i = 0; i < PositionsTotal(); i++)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagic)
         Track((ulong)PositionGetInteger(POSITION_IDENTIFIER));
   }

   if(InpUseEMAFilter)
   {
      g_emaH = iMA(_Symbol, InpEMATF, InpEMAPeriod, 0, MODE_EMA, InpEMAPrice);
      if(g_emaH == INVALID_HANDLE) { Print("Cannot create EMA indicator"); return INIT_FAILED; }
      if(g_draw && InpShowEMAOnChart && ChartIndicatorAdd(0, 0, g_emaH))
         g_emaChartName = ChartIndicatorName(0, 0, ChartIndicatorsTotal(0, 0) - 1);
   }

   EventSetTimer(1);
   PrintFormat("FathiShadowFlip started | %s | pip=%.5f | Tehran offset=%d min | tester=%s",
               _Symbol, g_pip, InpTehranOffsetMin, g_tester ? "yes" : "no");
   if(g_draw)
   {
      UpdatePanel();
      if(!g_tester && InpScanHistory) ScanHistory();
   }
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   if(g_emaChartName != "") ChartIndicatorDelete(0, 0, g_emaChartName);
   if(g_emaH != INVALID_HANDLE) { IndicatorRelease(g_emaH); g_emaH = INVALID_HANDLE; }
   g_emaChartName = "";
   if(g_draw) RemovePanel();
   if(g_tester) GlobalVariablesDeleteAll("FSB_");
}

void OnTick()
{
   CheckClosed();
   ManagePositions();

   if(InpCloseOnBlocked && InpUseTimeFilter && !TimeAllowed(Now()))
   {
      int b, s;
      if(CountMine(b, s) > 0 && TimeCurrent() - g_lastBlockedClose > 5)
      { g_lastBlockedClose = TimeCurrent(); CloseAllMine(); }
   }
   CheckSignals();
}

void OnTimer()
{
   CheckClosed();
   if(g_draw) UpdatePanel();
}

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(id != CHARTEVENT_OBJECT_CLICK) return;
   if(sparam == PFX_P + "BTN_SCAN")
   {
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      ScanHistory();
   }
   else if(sparam == PFX_P + "BTN_CLR")
   {
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      ClearMarks(PFX_S); ClearMarks(PFX_T);
      g_scanDone = false; g_scan.Reset();
      UpdatePanel();
   }
}

double OnTester()
{
   // optimisation criterion: net R * profit factor, damped by few trades
   if(g_live.n < 10) return 0.0;
   return g_live.cum * MathMin(g_live.PF(), 5.0);
}
//+------------------------------------------------------------------+
