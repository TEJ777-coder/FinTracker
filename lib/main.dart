import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_sms_inbox/flutter_sms_inbox.dart';
import 'package:another_telephony/telephony.dart' as tel;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:gal/gal.dart';
import 'package:notification_listener_service/notification_listener_service.dart';
import 'package:notification_listener_service/notification_event.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

typedef Txn = Map<String, dynamic>;
typedef Payee = Map<String, String>;

const String kBudgetPrefKey = 'fintracker_monthly_budget';
const String kTxnOverridesPrefKey = 'fintracker_txn_overrides_v1';
const String kPendingScanTagsPrefKey = 'fintracker_pending_scan_tags_v1';
const String kManualTxnsPrefKey = 'fintracker_manual_txns_v1';
const String kNotifTxnsPrefKey = 'fintracker_notif_txns_v1';
const String kGmailTxnsPrefKey = 'fintracker_gmail_txns_v1';
const String kYearlyAdjustmentsPrefKey = 'fintracker_yearly_adjustments_v1';
const String kMyUpiIdPrefKey = 'fintracker_my_upi_id_v1';
const String kMyUpiNamePrefKey = 'fintracker_my_upi_name_v1';
const String kRecentUpiPayeesPrefKey = 'fintracker_recent_upi_payees_v1';
const String kTxnChannelId = 'fintracker_txn_alerts';
const String kTxnChannelName = 'Transaction Quick-Tag Alerts';

// Allowed UPI & Indian Bank app packages for Notification Listener
const Set<String> kPaymentAppPackages = {
  'com.google.android.apps.nbu.paisa.user', // Google Pay
  'com.phonepe.app', // PhonePe
  'net.one97.paytm', // Paytm
  'in.org.npci.upiapp', // BHIM
  'in.amazon.mShop.android.shopping', // Amazon Pay
  'com.dreamplug.androidapp', // CRED
  'com.csam.icici.bank.imobile', // iMobile ICICI
  'com.snapwork.hdfc', // HDFC Bank
  'com.sbi.lotusintouch', // YONO SBI
  'com.axis.mobile', // Axis Mobile
  'com.msf.kbank.mobile', // Kotak
  'com.bob.mconnect', // Bank of Baroda
};

final FlutterLocalNotificationsPlugin _notificationsPlugin =
    FlutterLocalNotificationsPlugin();
final ValueNotifier<String?> _openEditBodyKeyNotifier = ValueNotifier<String?>(null);
final ValueNotifier<int> _smsRefreshTickNotifier = ValueNotifier<int>(0);

String _smsBodyKey(String body, double amount) {
  final normalized = body.trim();
  return 'sms|${amount.toStringAsFixed(2)}|${normalized.hashCode}';
}

String _sanitizePdfText(String input) {
  final cleaned = input
      .replaceAll('₹', 'Rs. ')
      .replaceAll(RegExp(r'[^\x20-\x7E]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return cleaned.isEmpty ? '-' : cleaned;
}

String _decodeHtmlEntities(String input) {
  return input
      .replaceAll('&amp;', '&')
      .replaceAll('&#39;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&nbsp;', ' ');
}

String _determineIncomeCategoryTop(String text) {
  final t = text.toLowerCase();
  bool hasWord(String words) =>
      RegExp(r'\b(' + words + r')\b', caseSensitive: false).hasMatch(text);

  if (t.contains('salary') || t.contains('stipend') || t.contains('payroll') || t.contains('wages') || t.contains('internship') || t.contains('reimbursement') || hasWord('cms')) {
    return 'Salary & Stipend';
  }
  if (t.contains('div') || t.contains('dividend') || t.contains('ach*') || t.contains('ach cr') || t.contains('ecs cr') || t.contains('interest') || t.contains('maturity')) {
    return 'Banking & Finance';
  }
  if (t.contains('cashback') || t.contains('cash back') || t.contains('reward') || t.contains('bonus') || t.contains('scratch')) {
    return 'Cashback & Rewards';
  }
  if (t.contains('refund') || t.contains('reversal') || t.contains('reversed') || t.contains('returned') || t.contains('cancelled') || t.contains('phonepe') || t.contains('paytm') || t.contains('gpay') || t.contains('google pay') || t.contains('amazon pay') || t.contains('razorpay')) {
    return 'Refunds & Reversals';
  }
  if (t.contains('rwallet') || t.contains('wallet') || t.contains('topup') || t.contains('top-up') || t.contains('recharged')) {
    return 'Wallet Top-ups';
  }
  if (t.contains('upi') || t.contains('imps') || t.contains('neft') || t.contains('rtgs') || t.contains('from') || hasWord('by|fvg')) {
    return 'Money Received';
  }
  return 'Other Income';
}

String _determineExpenseCategoryTop(String text) {
  final t = text.toLowerCase();
  bool hasWord(String words) =>
      RegExp(r'\b(' + words + r')\b', caseSensitive: false).hasMatch(text);

  if (t.contains('zomato') || t.contains('kfc') || t.contains('eatclub') || t.contains('swiggy') || t.contains('eatsure') || t.contains('faasos') || t.contains('dominos') || t.contains('mcdonalds') || t.contains('burger') || t.contains('pizza') || t.contains('biryani') || t.contains('wefit') || t.contains('behrouz') || t.contains('box8') || t.contains('oven story') || t.contains('starbucks') || t.contains('subway') || t.contains('chaayos') || t.contains('chai point') || t.contains('third wave') || t.contains('blue tokai') || t.contains('cafe') || t.contains('chai') || t.contains('bakery') || t.contains('sweets') || t.contains('snacks') || t.contains('juice') || t.contains('restaurant') || t.contains('hotel') || t.contains('canteen') || t.contains('tiffin') || t.contains('dhaba') || t.contains('shawarma') || t.contains('pani puri') || t.contains('chaat') || t.contains('vada') || t.contains('dosa') || t.contains('momos') || t.contains('wow momo') || t.contains('haldiram') || t.contains('bikanervala') || t.contains('mithai') || t.contains('farsan') || t.contains('namkeen') || t.contains('bhojanalaya') || t.contains('nashta') || t.contains('samosa') || t.contains('kachori') || t.contains('bhel') || t.contains('pav bhaji') || t.contains('lassi') || t.contains('falooda') || t.contains('kulfi') || t.contains('ice cream') || t.contains('baskin') || t.contains('naturals') || t.contains('tandoor') || t.contains('paratha') || t.contains('caterers') || t.contains('paan') || hasWord('tea|mess|puri|ccd')) {
    return 'Food & Dining';
  }

  if (t.contains('dmart') || t.contains('blinkit') || t.contains('groc') || t.contains('zepto') || t.contains('instamart') || t.contains('bigbasket') || t.contains('bbnow') || t.contains('bbdaily') || t.contains('jiomart') || t.contains('reliance fresh') || t.contains('country delight') || t.contains('licious') || t.contains('freshtohome') || t.contains('star bazaar') || t.contains('natures basket') || t.contains('mother dairy') || t.contains('supermarket') || t.contains('provision') || t.contains('general store') || t.contains('fruit') || t.contains('vegetable') || t.contains('dairy') || t.contains('milk') || t.contains('kirana') || t.contains('chicken') || t.contains('paneer') || t.contains('mutton') || t.contains('fish') || t.contains('meat') || t.contains('atta') || t.contains('flour') || t.contains('sabun') || t.contains('masala') || t.contains('pooja') || t.contains('sabzi') || t.contains('sabji') || t.contains('bhaji') || t.contains('doodh') || t.contains('dudh') || t.contains('chakki') || t.contains('bhandar') || t.contains('bazar') || t.contains('bazaar') || t.contains('rashan') || t.contains('ration') || t.contains('phool') || t.contains('flower') || t.contains('dry fruit') || t.contains('ghee') || t.contains('departmental') || hasWord('veg|mart|egg|eggs|oil|sto|store')) {
    return 'Groceries & Essentials';
  }

  if (t.contains('irctc') || t.contains('railone') || t.contains('railway') || t.contains('rwallet') || t.contains('uber') || t.contains('rapido') || t.contains('namma yatri') || t.contains('blusmart') || t.contains('chalo') || t.contains('yulu') || t.contains('porter') || t.contains('metro') || t.contains('redbus') || t.contains('abhibus') || t.contains('makemytrip') || t.contains('goibibo') || t.contains('cleartrip') || t.contains('ixigo') || t.contains('easemytrip') || t.contains('petrol') || t.contains('fuel') || t.contains('fastag') || t.contains('hpcl') || t.contains('bpcl') || t.contains('iocl') || t.contains('shell') || t.contains('toll') || t.contains('parking') || t.contains('travels') || t.contains('tours') || t.contains('rickshaw') || t.contains('garage') || t.contains('motors') || t.contains('tyre') || t.contains('indigo') || t.contains('air india') || t.contains('akasa') || t.contains('spicejet') || t.contains('airlines') || hasWord('ola|auto|uts|cab|taxi|mmt')) {
    return 'Travel & Transport';
  }

  if (t.contains('rent') || t.contains('hardware') || t.contains('electric') || t.contains('nobroker') || t.contains('urban company') || t.contains('plumber') || t.contains('carpenter') || t.contains('painter') || t.contains('cleaning') || t.contains('maintenance') || t.contains('society') || t.contains('furniture') || t.contains('ikea') || t.contains('broker') || t.contains('bijli') || t.contains('plywood') || t.contains('tiles') || t.contains('sanitary') || t.contains('electricals') || t.contains('welding') || t.contains('cement') || t.contains('steel') || t.contains('property') || t.contains('estate')) {
    return 'Housing & Maintenance';
  }

  if (t.contains('earbud') || t.contains('apple') || t.contains('github') || t.contains('kaggle') || t.contains('croma') || t.contains('reliance digital') || t.contains('vijay sales') || t.contains('samsung') || t.contains('oneplus')) {
    return 'Tech & Gadgets';
  }

  if (t.contains('college') || t.contains('vjti') || t.contains('terna') || t.contains('unstop') || t.contains('udemy') || t.contains('coursera') || t.contains('nptel') || t.contains('exam') || t.contains('tuition') || t.contains('library') || t.contains('books') || t.contains('xerox') || t.contains('print') || t.contains('photocopy') || t.contains('fees') || t.contains('university')) {
    return 'Education & Learning';
  }

  if (t.contains('spotify') || t.contains('saavn') || t.contains('netflix') || t.contains('youtube') || t.contains('prime') || t.contains('hotstar') || t.contains('jiocinema') || t.contains('sonyliv') || t.contains('bookmyshow') || t.contains('district') || t.contains('pvr') || t.contains('inox') || t.contains('sony') || t.contains('zee5') || t.contains('gaana') || t.contains('wynk') || t.contains('steam') || t.contains('playstation') || t.contains('xbox') || t.contains('google play') || t.contains('google one') || t.contains('icloud') || t.contains('canva') || t.contains('chatgpt') || t.contains('openai') || t.contains('claude') || t.contains('anthropic') || t.contains('notion') || t.contains('adobe') || t.contains('suno') || t.contains('snapchat') || t.contains('reddit')) {
    return 'Entertainment & Digital';
  }

  if (t.contains('loan') || t.contains('emi') || t.contains('ach-dr') || t.contains('ach d') || t.contains('ach/') || t.contains('ach*') || t.contains('si-dr') || t.contains('standing instruction') || t.contains('installment') || t.contains('instalment') || t.contains('repayment') || t.contains('finserv') || t.contains('bajaj') || t.contains('tata capital') || t.contains('home finance') || t.contains('hdb') || t.contains('muthoot') || t.contains('shriram') || t.contains('piramal') || t.contains('chola') || t.contains('navi') || t.contains('kreditbee') || t.contains('slice') || t.contains('lazypay') || t.contains('simpl') || t.contains('atm') || t.contains('cash withdrawal') || t.contains('mutual fund') || t.contains('insurance') || t.contains('charges') || t.contains('zerodha') || t.contains('groww') || t.contains('upstox') || t.contains('angel') || t.contains('iifl') || t.contains('securities') || t.contains('motilal') || t.contains('sharekhan') || t.contains('icicidirect') || t.contains('5paisa') || t.contains('fyers') || t.contains('smallcase') || t.contains('kuvera') || t.contains('credit card') || t.contains('interest') || t.contains('policy') || t.contains('nach') || t.contains('brokerage') || t.contains('demat') || t.contains('penalty') || t.contains('sms chg') || t.contains('amb chg') || t.contains('folio') || hasWord('sip|coin|cred|tax|gst|lic|ecs|nps|ppf|fd|rd|dhan')) {
    return 'Banking & Finance';
  }

  if (t.contains('jio') || t.contains('airtel') || t.contains('bsnl') || t.contains('vodafone') || t.contains('wifi') || t.contains('broadband') || t.contains('fiber') || t.contains('hathway') || t.contains('act fibernet') || t.contains('excitel') || t.contains('recharge') || t.contains('rechx') || t.contains('bbps') || t.contains('freecharge') || t.contains('mobikwik') || t.contains('famapp') || t.contains('electricity') || t.contains('mahadiscom') || t.contains('tata power') || t.contains('adani') || t.contains('indane') || t.contains('hp gas') || t.contains('mahanagar') || t.contains('bill') || t.contains('dth') || t.contains('tataplay') || t.contains('mseb') || t.contains('msedcl') || t.contains('torrent') || t.contains('bescom') || t.contains('bses') || t.contains('postpaid') || t.contains('prepaid') || t.contains('cable') || t.contains('dish') || hasWord('gas|mgl|best|igl|vi')) {
    return 'Utilities & Payments';
  }

  if (t.contains('clinic') || t.contains('pharmacy') || t.contains('medical') || t.contains('apollo') || t.contains('1mg') || t.contains('pharmeasy') || t.contains('netmeds') || t.contains('medplus') || t.contains('practo') || t.contains('thyrocare') || t.contains('lal path') || t.contains('metropolis') || t.contains('lenskart') || t.contains('wellness') || t.contains('hospital') || t.contains('diagnostic') || t.contains('dental') || t.contains('gym') || t.contains('cultfit') || t.contains('cult.fit') || t.contains('fitness') || t.contains('healthkart') || t.contains('muscleblaze') || t.contains('nakpro') || t.contains('beastlife') || t.contains('whey') || t.contains('protein') || t.contains('supplement') || t.contains('chemist') || t.contains('druggist') || t.contains('dawakhana') || t.contains('dawa') || t.contains('pathology') || t.contains('ayurved') || t.contains('homeo') || t.contains('optical') || t.contains('physio') || t.contains('nursing') || hasWord('lab|dr|doctor')) {
    return 'Health & Medical';
  }

  if (t.contains('inkhub') || t.contains('stationery') || t.contains('amazon') || t.contains('flipkart') || t.contains('myntra') || t.contains('meesho') || t.contains('ajio') || t.contains('zudio') || t.contains('nykaa') || t.contains('purplle') || t.contains('tira') || t.contains('westside') || t.contains('pantaloons') || t.contains('shoppers stop') || t.contains('trends') || t.contains('decathlon') || t.contains('titan') || t.contains('zara') || t.contains('uniqlo') || t.contains('nike') || t.contains('adidas') || t.contains('puma') || t.contains('bata') || t.contains('snitch') || t.contains('bewakoof') || t.contains('souled store') || t.contains('perfume') || t.contains('footwear') || t.contains('garment') || t.contains('fashion') || t.contains('tailor') || t.contains('traders') || t.contains('enterprises') || t.contains('agency') || t.contains('centr') || t.contains('vastra') || t.contains('saree') || t.contains('cloth') || t.contains('emporium') || t.contains('collection') || t.contains('jewellers') || t.contains('shoes') || t.contains('chappal') || t.contains('salon') || t.contains('saloon') || t.contains('parlour') || t.contains('barber') || t.contains('laundry') || t.contains('dryclean') || t.contains('novelty') || t.contains('gifts') || t.contains('loadshare') || t.contains('delhivery') || t.contains('bluedart') || t.contains('dtdc') || t.contains('ekart') || t.contains('shadowfax') || t.contains('courier') || t.contains('logistics') || hasWord('ms|shop|hm')) {
    return 'Shopping & Retail';
  }

  if (t.contains('mom') || t.contains('dad') || t.contains('brother') || t.contains('friend') || t.contains('fvg:') || RegExp(r';\s*[a-zA-Z\s]+\s+credited', caseSensitive: false).hasMatch(text)) {
    return 'Personal & Transfers';
  }
  return 'General Expenses';
}

String _extractMerchantTop(String text) {
  final iciciMatch = RegExp(r';\s*([a-zA-Z\s]+?)\s+credited', caseSensitive: false).firstMatch(text);
  if (iciciMatch != null) return iciciMatch.group(1)!.trim();

  final fvgMatch = RegExp(r'fvg:\s*([a-zA-Z\s]+?)(?:\s+avl|\.|,|$)', caseSensitive: false).firstMatch(text);
  if (fvgMatch != null) return fvgMatch.group(1)!.trim();

  final towardsMatch = RegExp(r'towards\s+(?:autopay\s+for\s+)?([a-zA-Z0-9\s]+?)(?:\s+via|,|\.|$)', caseSensitive: false).firstMatch(text);
  if (towardsMatch != null) return towardsMatch.group(1)!.trim();

  final achMatch = RegExp(r'info\s+ach\*([a-zA-Z0-9]+)', caseSensitive: false).firstMatch(text);
  if (achMatch != null) return achMatch.group(1)!.trim();

  final dynamicMatch = RegExp(r'(?:to|at|from)\s+([a-zA-Z]+(?:\s+[a-zA-Z]+)?)', caseSensitive: false).firstMatch(text);
  if (dynamicMatch != null) {
    String extracted = dynamicMatch.group(1) ?? '';
    extracted = extracted.replaceAll(RegExp(r'\b(via|using|for|your)\b', caseSensitive: false), '').trim();
    if (extracted.isNotEmpty) return extracted[0].toUpperCase() + extracted.substring(1);
  }
  return 'Transaction';
}

Txn? _parseSmsBodyToTxn(String body, DateTime date, {String source = 'SMS'}) {
  final tBody = body.toLowerCase();
  final amountRegEx = RegExp(
    r'(?:₹|rs[\.:]?\s*|inr\s*|paid\s+|received\s+|sent\s+|transferred\s+|deducted\s+|debited\s+|credited\s+(?:for\s+)?)([\d,]+(?:\.\d{1,2})?)',
    caseSensitive: false,
  );
  final txnRegEx = RegExp(
    r'(?:txn ?id|ref ?no|upi ?ref|upi|utr|reference|rrn)[\s:=-]*([a-zA-Z0-9]{6,20})',
    caseSensitive: false,
  );
  final expenseRegEx = RegExp(r'\b(paid|debited|spent|sent|transferred|deducted)\b', caseSensitive: false);
  final incomeRegEx = RegExp(r'\b(received|credited|added|deposited)\b', caseSensitive: false);

  bool isExpense = expenseRegEx.hasMatch(tBody);
  bool isIncome = incomeRegEx.hasMatch(tBody);

  bool isPromoSpam = tBody.contains('discount') ||
      tBody.contains('recharge with') ||
      tBody.contains('offer') ||
      tBody.contains('will be debited') ||
      tBody.contains('check your ledger') ||
      tBody.contains('iiflcs') ||
      tBody.contains('requesting') ||
      tBody.contains('requested');

  if (isExpense && isIncome && expenseRegEx.hasMatch(tBody)) {
    isIncome = false;
  }

  if ((!isExpense && !isIncome) || isPromoSpam) return null;

  final match = amountRegEx.firstMatch(body);
  if (match == null) return null;

  final rawAmount = (match.group(1) ?? '0').replaceAll(',', '');
  final amount = double.tryParse(rawAmount) ?? 0.0;
  if (amount <= 0) return null;

  final category = isIncome ? _determineIncomeCategoryTop(body) : _determineExpenseCategoryTop(body);
  final merchant = _extractMerchantTop(body);
  final isRecurring = tBody.contains('premium') ||
      tBody.contains('renewal') ||
      tBody.contains('recharge') ||
      tBody.contains('autopay') ||
      tBody.contains('mandate') ||
      tBody.contains('subscription') ||
      tBody.contains('emi') ||
      tBody.contains('loan') ||
      tBody.contains('nach') ||
      tBody.contains('ach-dr') ||
      RegExp(r'\bsip\b', caseSensitive: false).hasMatch(body);

  final txnMatch = txnRegEx.firstMatch(body);
  final txnId = txnMatch != null ? txnMatch.group(1)?.toUpperCase() : 'N/A';

  return {
    'amount': amount,
    'merchant': merchant,
    'manualMerchant': null,
    'category': category,
    'date': date,
    'body': body,
    'source': source,
    'isIncome': isIncome,
    'isRecurring': isRecurring,
    'txnId': txnId,
    'manualTxnId': null,
    'isFraud': false,
    'manualIsIncome': null,
    'manualCategory': null,
  };
}

Future<void> _initLocalNotifications() async {
  const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
  const initSettings = InitializationSettings(android: androidSettings);

  await _notificationsPlugin.initialize(
    settings: initSettings,
    onDidReceiveNotificationResponse: _onForegroundNotificationResponse,
    onDidReceiveBackgroundNotificationResponse: _onBackgroundNotificationResponse,
  );
}

Future<void> _applyQuickTagFromResponse(NotificationResponse response) async {
  final payloadRaw = response.payload;
  final actionId = response.actionId ?? '';
  if (payloadRaw == null || payloadRaw.isEmpty) return;

  try {
    final payload = jsonDecode(payloadRaw) as Map<String, dynamic>;
    final bodyKey = '${payload['bodyKey'] ?? ''}';
    if (bodyKey.isEmpty) return;

    if (actionId.startsWith('tag:')) {
      final chosenCategory = actionId.substring(4);
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final rawOverrides = prefs.getString(kTxnOverridesPrefKey);

      Map<String, dynamic> overrides = {};
      if (rawOverrides != null && rawOverrides.isNotEmpty) {
        overrides = Map<String, dynamic>.from(jsonDecode(rawOverrides) as Map);
      }

      final existing = overrides[bodyKey] is Map
          ? Map<String, dynamic>.from(overrides[bodyKey] as Map)
          : <String, dynamic>{};

      existing['manualCategory'] = chosenCategory;
      if (payload['merchant'] != null && existing['manualMerchant'] == null) {
        existing['manualMerchant'] = payload['merchant'];
      }
      overrides[bodyKey] = existing;
      await prefs.setString(kTxnOverridesPrefKey, jsonEncode(overrides));
    }
  } catch (_) {}
}

void _onForegroundNotificationResponse(NotificationResponse response) async {
  final actionId = response.actionId ?? '';
  if (actionId.startsWith('tag:')) {
    await _applyQuickTagFromResponse(response);
    _smsRefreshTickNotifier.value++;
  } else {
    final payloadRaw = response.payload;
    if (payloadRaw != null && payloadRaw.isNotEmpty) {
      try {
        final payload = jsonDecode(payloadRaw) as Map<String, dynamic>;
        final bodyKey = '${payload['bodyKey'] ?? ''}';
        if (bodyKey.isNotEmpty) {
          _openEditBodyKeyNotifier.value = bodyKey;
        }
      } catch (_) {}
    }
  }
}

@pragma('vm:entry-point')
Future<void> _onBackgroundNotificationResponse(NotificationResponse response) async {
  WidgetsFlutterBinding.ensureInitialized();
  await _applyQuickTagFromResponse(response);
}

Future<void> _processIncomingSmsAndNotify(String body, int? dateMs) async {
  final txDate = dateMs != null
      ? DateTime.fromMillisecondsSinceEpoch(dateMs)
      : DateTime.now();
  final parsed = _parseSmsBodyToTxn(body, txDate, source: 'SMS');
  if (parsed == null) return;

  final double amount = (parsed['amount'] as num).toDouble();
  final bool isIncome = parsed['isIncome'] == true;
  String merchant = '${parsed['merchant'] ?? 'Transaction'}';
  String category = '${parsed['category'] ?? 'General Expenses'}';
  final String txnId = '${parsed['txnId'] ?? 'N/A'}';
  final String bodyKey = _smsBodyKey(body, amount);

  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  bool matchedFromPending = false;

  final rawPending = prefs.getString(kPendingScanTagsPrefKey);
  if (rawPending != null && rawPending.isNotEmpty) {
    try {
      final decodedList = jsonDecode(rawPending) as List<dynamic>;
      final List<Txn> remaining = [];
      for (final item in decodedList) {
        if (item is! Map) continue;
        final map = Txn.from(item);
        final pIsIncome = map['isIncome'] == true;
        final pAmt = (map['amount'] as num?)?.toDouble() ?? 0.0;
        final pTime = DateTime.tryParse('${map['timestamp'] ?? ''}');
        final diffMin = pTime != null ? txDate.difference(pTime).inMinutes : 999;

        if (!matchedFromPending &&
            pIsIncome == isIncome &&
            (pAmt - amount).abs() < 0.01 &&
            diffMin >= -2 &&
            diffMin <= 15) {
          final pendingMerchant = '${map['merchant'] ?? ''}'.trim();
          if (pendingMerchant.isNotEmpty) {
            merchant = pendingMerchant;
          }
          category = '${map['category'] ?? category}';
          matchedFromPending = true;

          final rawOverrides = prefs.getString(kTxnOverridesPrefKey);
          Map<String, dynamic> overrides = {};
          if (rawOverrides != null && rawOverrides.isNotEmpty) {
            try {
              overrides = Map<String, dynamic>.from(jsonDecode(rawOverrides) as Map);
            } catch (_) {}
          }
          overrides[bodyKey] = {
            if (pendingMerchant.isNotEmpty) 'manualMerchant': pendingMerchant,
            'manualCategory': category,
            'isFraud': false,
          };
          await prefs.setString(kTxnOverridesPrefKey, jsonEncode(overrides));
        } else {
          remaining.add(map);
        }
      }
      if (matchedFromPending) {
        await prefs.setString(kPendingScanTagsPrefKey, jsonEncode(remaining));
      }
    } catch (_) {}
  }

  final String quick1 = isIncome
      ? (category == 'Salary & Stipend' ? 'Money Received' : 'Salary & Stipend')
      : (category == 'Food & Dining' ? 'Groceries & Essentials' : 'Food & Dining');
  final String quick2 = isIncome
      ? (category == 'Refunds & Reversals' ? 'Cashback & Rewards' : 'Refunds & Reversals')
      : (category == 'Travel & Transport' ? 'Shopping & Retail' : 'Travel & Transport');

  final String shortLabel1 = quick1.split(' & ').first;
  final String shortLabel2 = quick2.split(' & ').first;

  final String prefix = isIncome ? 'Received' : 'Spent';
  final String title = '$prefix ₹${amount.toStringAsFixed(0)} • $merchant';
  final String tagSource = matchedFromPending
      ? (isIncome ? 'My QR Tag' : 'Scan & Pay Tag')
      : 'Auto-tagged';
  final String bigBody = '$tagSource: $category\nTxn ID: $txnId\nTap a category below to re-tag in 1 tap.';

  final details = NotificationDetails(
    android: AndroidNotificationDetails(
      kTxnChannelId,
      kTxnChannelName,
      channelDescription: 'Instant transaction alerts with 1-tap category buttons',
      importance: Importance.max,
      priority: Priority.high,
      styleInformation: BigTextStyleInformation(
        bigBody,
        contentTitle: title,
        summaryText: 'FinTracker • 1-Tap Tag',
      ),
      actions: [
        AndroidNotificationAction(
          'tag:$quick1',
          shortLabel1,
          cancelNotification: true,
          showsUserInterface: false,
        ),
        AndroidNotificationAction(
          'tag:$quick2',
          shortLabel2,
          cancelNotification: true,
          showsUserInterface: false,
        ),
        const AndroidNotificationAction(
          'edit',
          'Edit',
          cancelNotification: true,
          showsUserInterface: true,
        ),
      ],
    ),
  );

  final payloadJson = jsonEncode({
    'bodyKey': bodyKey,
    'merchant': merchant,
    'amount': amount,
  });

  final notifId = DateTime.now().millisecondsSinceEpoch.remainder(100000);
  await _notificationsPlugin.show(
    id: notifId,
    title: title,
    body: '$tagSource: $category • Txn: $txnId',
    notificationDetails: details,
    payload: payloadJson,
  );
}

@pragma('vm:entry-point')
Future<void> _backgroundSmsHandler(tel.SmsMessage message) async {
  WidgetsFlutterBinding.ensureInitialized();
  final body = message.body ?? '';
  if (body.isEmpty) return;
  await _initLocalNotifications();
  await _processIncomingSmsAndNotify(body, message.date);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _initLocalNotifications();

  final launchDetails = await _notificationsPlugin.getNotificationAppLaunchDetails();
  if (launchDetails?.didNotificationLaunchApp ?? false) {
    final payloadRaw = launchDetails?.notificationResponse?.payload;
    if (payloadRaw != null && payloadRaw.isNotEmpty) {
      try {
        final payload = jsonDecode(payloadRaw) as Map<String, dynamic>;
        final bodyKey = '${payload['bodyKey'] ?? ''}';
        if (bodyKey.isNotEmpty) {
          _openEditBodyKeyNotifier.value = bodyKey;
        }
      } catch (_) {}
    }
  }

  runApp(const MaterialApp(
    title: 'FinTracker',
    debugShowCheckedModeBanner: false,
    home: MasterExpenseTracker(),
  ));
}

class MasterExpenseTracker extends StatefulWidget {
  const MasterExpenseTracker({super.key});
  @override
  State<MasterExpenseTracker> createState() => _MasterExpenseTrackerState();
}

class _MasterExpenseTrackerState extends State<MasterExpenseTracker> with WidgetsBindingObserver {
  int _currentIndex = 0;
  final SmsQuery _query = SmsQuery();

  List<Txn> _allTransactions = [];
  List<Txn> _smsTransactions = [];
  List<Txn> _notifTransactions = [];
  List<Txn> _gmailTransactions = [];
  List<Txn> _manualTransactions = [];

  // Notification Listener & Gmail Sync state
  StreamSubscription<ServiceNotificationEvent>? _notifSub;
  bool _notifAccessGranted = false;
  final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: ['https://www.googleapis.com/auth/gmail.readonly'],
  );
  GoogleSignInAccount? _gmailAccount;
  bool _isSyncingGmail = false;

  // App-to-App Pay via UPI state
  List<Payee> _recentUpiPayees = [];
  Txn? _activeUpiPayment;
  bool _isShowingUpiConfirmDialog = false;

  final TextEditingController _historySearchController = TextEditingController();
  String _historySearchQuery = '';

  int _selectedMonth = DateTime.now().month;
  int _selectedYear = DateTime.now().year;
  late int _copilotMonth = DateTime.now().month;
  late int _overviewYear = DateTime.now().year;
  double _monthlyBudget = 5000.0;

  String _myUpiId = '';
  String _myUpiName = '';

  Map<String, Txn> _savedOverrides = {};
  List<Txn> _pendingScanTags = [];
  Map<int, Txn> _yearlyAdjustments = {};

  final List<int> _availableYears =
      ({2024, 2025, 2026, 2027, DateTime.now().year}.toList()..sort());

  final List<String> _expenseCategories = [
    'Food & Dining', 'Groceries & Essentials', 'Travel & Transport',
    'Housing & Maintenance', 'Tech & Gadgets', 'Education & Learning',
    'Entertainment & Digital', 'Utilities & Payments', 'Banking & Finance',
    'Health & Medical', 'Shopping & Retail', 'Personal & Transfers', 'General Expenses'
  ];

  final List<String> _incomeCategories = [
    'Salary & Stipend', 'Banking & Finance', 'Cashback & Rewards',
    'Refunds & Reversals', 'Wallet Top-ups', 'Money Received', 'Other Income'
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _openEditBodyKeyNotifier.addListener(_handlePendingNotificationEdit);
    _smsRefreshTickNotifier.addListener(_handleNotificationQuickTagRefresh);
    _initAppData();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _notifSub?.cancel();
    _historySearchController.dispose();
    _openEditBodyKeyNotifier.removeListener(_handlePendingNotificationEdit);
    _smsRefreshTickNotifier.removeListener(_handleNotificationQuickTagRefresh);
    super.dispose();
  }

  void _ensureYearAvailable(int year) {
    if (!_availableYears.contains(year)) {
      _availableYears.add(year);
      _availableYears.sort();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // If user just returned from an App-to-App UPI payment, prompt instant logging
      if (_activeUpiPayment != null && !_isShowingUpiConfirmDialog) {
        final pending = _activeUpiPayment!;
        _activeUpiPayment = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _showUpiReturnConfirmDialog(pending);
        });
      }

      Future.delayed(const Duration(seconds: 1), () async {
        if (!mounted) return;
        await _checkAndStartNotificationListener();
        await _loadPreferences();
        await _readAndParseSms();
      });
    }
  }

  Future<void> _handleNotificationQuickTagRefresh() async {
    await _loadPreferences();
    if (mounted) {
      setState(() {
        _rebuildCombinedTransactions();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Category updated from notification!')),
      );
    }
  }

  void _handlePendingNotificationEdit() {
    final targetBodyKey = _openEditBodyKeyNotifier.value;
    if (targetBodyKey == null || targetBodyKey.isEmpty || !mounted) return;

    Txn? matched;
    for (final tx in _allTransactions) {
      final key = _smsBodyKey('${tx['body'] ?? ''}', (tx['amount'] as num).toDouble());
      if (key == targetBodyKey) {
        matched = tx;
        break;
      }
    }

    if (matched != null) {
      _openEditBodyKeyNotifier.value = null;
      final dt = matched['date'] as DateTime;
      setState(() {
        _ensureYearAvailable(dt.year);
        _currentIndex = 2;
        _selectedMonth = dt.month;
        _selectedYear = dt.year;
        _overviewYear = dt.year;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _showEditTransactionDialog(matched!, setState);
        }
      });
    }
  }

  Future<void> _initAppData() async {
    await _requestPermissionsAndStartSmsListener();
    await _checkAndStartNotificationListener();
    await _loadPreferences();
    await _readAndParseSms();
    await _trySilentGmailSignIn();
    _handlePendingNotificationEdit();
  }

  // ---------------- APP-TO-APP PAY VIA UPI ----------------

  Future<void> _saveRecentUpiPayee(String vpa, String name) async {
    final cleanVpa = vpa.trim();
    if (cleanVpa.isEmpty) return;
    final cleanName = name.trim().isEmpty ? cleanVpa.split('@').first : name.trim();

    _recentUpiPayees.removeWhere((p) => (p['vpa'] ?? '').toLowerCase() == cleanVpa.toLowerCase());
    _recentUpiPayees.insert(0, {'vpa': cleanVpa, 'name': cleanName});
    if (_recentUpiPayees.length > 8) {
      _recentUpiPayees = _recentUpiPayees.sublist(0, 8);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kRecentUpiPayeesPrefKey, jsonEncode(_recentUpiPayees));
    } catch (_) {}
  }

  Future<bool> _launchDirectUpiPayment({
    required String vpa,
    required String merchant,
    required double amount,
    required String category,
    String note = '',
    String? signedRawQr,
  }) async {
    final cleanVpa = vpa.trim();
    final cleanMerchant = merchant.trim().isEmpty ? cleanVpa.split('@').first : merchant.trim();
    final cleanNote = note.replaceAll('&', 'and').trim();

    await _saveRecentUpiPayee(cleanVpa, cleanMerchant);
    // Also arm pending tag in case SMS/notification arrives before manual confirmation
    await _savePendingScanTag(cleanMerchant, category, amount, isIncome: false);

    final String upiUriStr;
    if (signedRawQr != null && Uri.parse(signedRawQr).queryParameters.containsKey('sign')) {
      upiUriStr = signedRawQr;
    } else {
      upiUriStr = _buildMyUpiUri(
        vpa: cleanVpa,
        name: cleanMerchant,
        amount: amount,
        note: cleanNote.isEmpty ? category : cleanNote,
      );
    }

    _activeUpiPayment = {
      'vpa': cleanVpa,
      'merchant': cleanMerchant,
      'amount': amount,
      'category': category,
      'note': cleanNote,
      'timestamp': DateTime.now(),
    };

    try {
      final launched = await launchUrl(
        Uri.parse(upiUriStr),
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        _activeUpiPayment = null;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No UPI app found to handle direct payment.')),
          );
        }
        return false;
      }
      return true;
    } catch (e) {
      _activeUpiPayment = null;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open UPI app: $e')),
        );
      }
      return false;
    }
  }

  Future<void> _logDirectUpiTransaction({
    required double amount,
    required String merchant,
    required String vpa,
    required String category,
    required String note,
    required String refId,
  }) async {
    final now = DateTime.now();
    final cleanRef = refId.trim().isEmpty ? 'UPI_DIRECT' : refId.trim().toUpperCase();
    final notePart = note.trim().isNotEmpty ? ' • Note: ${note.trim()}' : '';

    final newUpiTx = <String, dynamic>{
      'amount': amount,
      'merchant': merchant,
      'manualMerchant': null,
      'category': category,
      'date': now,
      'body': 'Paid ₹${amount.toStringAsFixed(2)} to $merchant ($vpa) via FinTracker UPI$notePart',
      'source': 'UPI Direct',
      'isIncome': false,
      'isRecurring': false,
      'txnId': cleanRef,
      'manualTxnId': null,
      'isFraud': false,
      'manualIsIncome': null,
      'manualCategory': category,
    };

    _manualTransactions.insert(0, newUpiTx);
    await _saveManualTransactionsPref();

    if (mounted) {
      setState(() {
        _ensureYearAvailable(now.year);
        _selectedMonth = now.month;
        _selectedYear = now.year;
        _copilotMonth = now.month;
        _overviewYear = now.year;
        _rebuildCombinedTransactions();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Logged ₹${amount.toStringAsFixed(0)} to $merchant under $category (App-to-App)!'),
        ),
      );
    }
  }

  void _showUpiReturnConfirmDialog(Txn payment) {
    _isShowingUpiConfirmDialog = true;
    final refController = TextEditingController();
    final double amount = (payment['amount'] as num).toDouble();
    final String merchant = '${payment['merchant'] ?? 'UPI Payee'}';
    final String vpa = '${payment['vpa'] ?? ''}';
    final String category = '${payment['category'] ?? _expenseCategories.first}';
    final String note = '${payment['note'] ?? ''}';

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Row(
            children: [
              Icon(Icons.verified_outlined, color: Colors.deepPurpleAccent),
              SizedBox(width: 8),
              Expanded(child: Text('Confirm UPI Payment', style: TextStyle(fontSize: 18))),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Did your payment of ₹${amount.toStringAsFixed(amount.truncateToDouble() == amount ? 0 : 2)} to $merchant succeed?',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Text(
                  'UPI ID: $vpa\nCategory: $category',
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: refController,
                  decoration: const InputDecoration(
                    labelText: 'UPI Ref / UTR ID (Optional)',
                    hintText: 'e.g., 435123456789',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Logs instantly without needing SMS or Gmail. Auto-deduplicates if a bank alert arrives later.',
                  style: TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                _isShowingUpiConfirmDialog = false;
                Navigator.pop(context);
              },
              child: const Text('Failed / Cancel', style: TextStyle(color: Colors.redAccent)),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.deepPurpleAccent,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.check, size: 18),
              label: Text('Yes, Log ₹${amount.toStringAsFixed(0)}'),
              onPressed: () async {
                _isShowingUpiConfirmDialog = false;
                final ref = refController.text.trim();
                Navigator.pop(context);
                await _logDirectUpiTransaction(
                  amount: amount,
                  merchant: merchant,
                  vpa: vpa,
                  category: category,
                  note: note,
                  refId: ref,
                );
              },
            ),
          ],
        );
      },
    ).then((_) => _isShowingUpiConfirmDialog = false);
  }

  void _showPayViaUpiSheet({
    String? prefillVpa,
    String? prefillName,
    String? prefillAmount,
  }) {
    final vpaController = TextEditingController(text: prefillVpa ?? '');
    final nameController = TextEditingController(text: prefillName ?? '');
    final amountController = TextEditingController(text: prefillAmount ?? '');
    final noteController = TextEditingController();
    String selectedCategory = _expenseCategories.first;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                16,
                20,
                MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 14),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    const Row(
                      children: [
                        Icon(Icons.send_to_mobile, color: Colors.deepPurpleAccent),
                        SizedBox(width: 8),
                        Text(
                          'Pay via UPI (App-to-App)',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Opens GPay, PhonePe, or Paytm directly and logs on return—no SMS or Gmail needed.',
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                    if (_recentUpiPayees.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Recent Payees',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black54),
                      ),
                      const SizedBox(height: 6),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: _recentUpiPayees.map((payee) {
                            final pName = payee['name'] ?? payee['vpa'] ?? '';
                            final pVpa = payee['vpa'] ?? '';
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ActionChip(
                                avatar: const Icon(Icons.person, size: 15, color: Colors.deepPurpleAccent),
                                label: Text(pName, style: const TextStyle(fontSize: 12)),
                                backgroundColor: Colors.deepPurple.shade50,
                                side: BorderSide.none,
                                onPressed: () {
                                  setSheetState(() {
                                    vpaController.text = pVpa;
                                    nameController.text = pName;
                                  });
                                },
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    TextField(
                      controller: vpaController,
                      keyboardType: TextInputType.emailAddress,
                      decoration: InputDecoration(
                        labelText: 'Receiver UPI ID',
                        hintText: 'e.g., merchant@okaxis or 9876543210@ybl',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.qr_code_scanner, color: Colors.deepPurpleAccent),
                          tooltip: 'Scan QR instead',
                          onPressed: () {
                            Navigator.pop(context);
                            _openScanAndPay();
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: nameController,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Payee / Shop Name',
                        hintText: 'e.g., Tea Stall, Rahul, Kirana',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: amountController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Amount',
                              prefixText: '₹ ',
                              hintText: 'e.g., 100',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: noteController,
                            decoration: const InputDecoration(
                              labelText: 'Note (Optional)',
                              hintText: 'e.g., Lunch',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: selectedCategory,
                      decoration: const InputDecoration(
                        labelText: 'Category',
                        border: OutlineInputBorder(),
                      ),
                      items: _expenseCategories
                          .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                          .toList(),
                      onChanged: (val) => setSheetState(() => selectedCategory = val!),
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.deepPurpleAccent,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        icon: const Icon(Icons.bolt),
                        label: const Text(
                          'Pay via UPI App',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                        ),
                        onPressed: () async {
                          final vpa = vpaController.text.trim();
                          final parts = vpa.split('@');
                          if (parts.length != 2 || parts[0].isEmpty || parts[1].isEmpty || vpa.contains(' ')) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Enter a valid UPI ID (e.g., name@ybl).')),
                            );
                            return;
                          }
                          final amt = double.tryParse(amountController.text.trim());
                          if (amt == null || amt <= 0) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Enter a valid amount.')),
                            );
                            return;
                          }
                          final merchant = nameController.text.trim().isEmpty
                              ? parts[0]
                              : nameController.text.trim();
                          final note = noteController.text.trim();
                          final cat = selectedCategory;

                          if (context.mounted) Navigator.pop(context);
                          await _launchDirectUpiPayment(
                            vpa: vpa,
                            merchant: merchant,
                            amount: amt,
                            category: cat,
                            note: note,
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ---------------- NOTIFICATION LISTENER (GPAY / PHONEPE / PAYTM / BANKS) ----------------

  Future<void> _checkAndStartNotificationListener() async {
    try {
      final granted = await NotificationListenerService.isPermissionGranted();
      if (mounted) {
        setState(() => _notifAccessGranted = granted);
      }
      if (granted && _notifSub == null) {
        _notifSub = NotificationListenerService.notificationsStream.listen((event) async {
          if (event.hasRemoved == true) return;
          final pkg = (event.packageName ?? '').toLowerCase();
          if (!kPaymentAppPackages.contains(pkg)) return;

          final title = (event.title ?? '').trim();
          final content = (event.content ?? '').trim();
          final combined = '$title $content'.trim();
          if (combined.isEmpty) return;

          final parsed = _parseSmsBodyToTxn(combined, DateTime.now(), source: 'UPI App');
          if (parsed == null) return;

          final bodyKey = _smsBodyKey(combined, (parsed['amount'] as num).toDouble());
          final alreadyExists = _notifTransactions.any((t) {
            final existingKey = _smsBodyKey('${t['body'] ?? ''}', (t['amount'] as num).toDouble());
            final diffSec = (parsed['date'] as DateTime).difference(t['date'] as DateTime).inSeconds.abs();
            return existingKey == bodyKey && diffSec < 120;
          });
          if (alreadyExists) return;

          _notifTransactions.insert(0, parsed);
          await _saveTxnListPref(kNotifTxnsPrefKey, _notifTransactions);
          if (mounted) {
            setState(() => _rebuildCombinedTransactions());
          }
          await _matchPendingScanTags();
        });
      }
    } catch (_) {}
  }

  // ---------------- GMAIL BANK ALERT SYNC (PARALLEL & TIMEOUT-SAFE) ----------------

  Future<void> _trySilentGmailSignIn() async {
    try {
      final account = await _googleSignIn.signInSilently();
      if (account != null && mounted) {
        setState(() => _gmailAccount = account);
      }
    } catch (_) {}
  }

  Future<void> _connectAndSyncGmail({StateSetter? sheetSetState}) async {
    try {
      if (mounted) setState(() => _isSyncingGmail = true);
      sheetSetState?.call(() {});

      final account = _gmailAccount ?? await _googleSignIn.signIn();
      if (account == null) {
        if (mounted) setState(() => _isSyncingGmail = false);
        sheetSetState?.call(() {});
        return;
      }

      if (mounted) setState(() => _gmailAccount = account);
      final headers = await account.authHeaders;

      // Broader query to catch ₹1 / Rs. / INR alerts across Indian banks
      final query = Uri.encodeQueryComponent(
        '(debited OR credited OR "UPI" OR "transaction" OR "paid" OR "received") (INR OR Rs OR ₹) newer_than:90d',
      );
      final listUrl = Uri.parse(
        'https://gmail.googleapis.com/gmail/v1/users/me/messages?maxResults=40&q=$query',
      );
      final listRes = await http
          .get(listUrl, headers: headers)
          .timeout(const Duration(seconds: 15));
      if (listRes.statusCode != 200) {
        throw Exception('Gmail API error ${listRes.statusCode}');
      }

      final listData = jsonDecode(listRes.body) as Map<String, dynamic>;
      final messages = (listData['messages'] as List<dynamic>?) ?? [];
      final List<Txn> fetched = [];

      // Fetch metadata in parallel chunks of 8 for much faster sync on slow networks
      const int batchSize = 8;
      for (int i = 0; i < messages.length; i += batchSize) {
        final batch = messages.sublist(
          i,
          (i + batchSize > messages.length) ? messages.length : i + batchSize,
        );

        final results = await Future.wait(batch.map((m) async {
          final id = m['id'];
          if (id == null) return null;
          try {
            final msgUrl = Uri.parse(
              'https://gmail.googleapis.com/gmail/v1/users/me/messages/$id?format=metadata&metadataHeaders=Subject&metadataHeaders=Date',
            );
            final msgRes = await http
                .get(msgUrl, headers: headers)
                .timeout(const Duration(seconds: 12));
            if (msgRes.statusCode != 200) return null;

            final msgData = jsonDecode(msgRes.body) as Map<String, dynamic>;
            final snippet = _decodeHtmlEntities((msgData['snippet'] ?? '').toString());

            // Extract Subject header so alerts with amount/status in Subject are parsed
            String subject = '';
            final payloadHeaders = (msgData['payload']?['headers'] as List<dynamic>?) ?? [];
            for (final h in payloadHeaders) {
              if (h is Map && '${h['name']}'.toLowerCase() == 'subject') {
                subject = _decodeHtmlEntities('${h['value'] ?? ''}');
                break;
              }
            }

            final combinedText = '$subject $snippet'.trim();
            final internalDateMs = int.tryParse('${msgData['internalDate'] ?? ''}');
            final dt = internalDateMs != null
                ? DateTime.fromMillisecondsSinceEpoch(internalDateMs)
                : DateTime.now();

            return _parseSmsBodyToTxn(combinedText, dt, source: 'Gmail');
          } catch (_) {
            return null;
          }
        }));

        for (final tx in results) {
          if (tx != null) fetched.add(tx);
        }
      }

      _gmailTransactions = fetched;
      await _saveTxnListPref(kGmailTxnsPrefKey, _gmailTransactions);

      if (mounted) {
        setState(() {
          _isSyncingGmail = false;
          _rebuildCombinedTransactions();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Synced ${fetched.length} bank alerts from Gmail!')),
        );
      }
      sheetSetState?.call(() {});
    } on TimeoutException {
      if (mounted) {
        setState(() => _isSyncingGmail = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Network too slow—Gmail sync timed out. Try on Wi-Fi.')),
        );
      }
      sheetSetState?.call(() {});
    } catch (e) {
      if (mounted) {
        setState(() => _isSyncingGmail = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gmail sync failed: $e')),
        );
      }
      sheetSetState?.call(() {});
    }
  }

  Future<void> _disconnectGmail({StateSetter? sheetSetState}) async {
    await _googleSignIn.signOut();
    _gmailTransactions = [];
    await _saveTxnListPref(kGmailTxnsPrefKey, _gmailTransactions);
    if (mounted) {
      setState(() {
        _gmailAccount = null;
        _rebuildCombinedTransactions();
      });
    }
    sheetSetState?.call(() {});
  }

  void _showSyncSourcesSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  const Text(
                    'Transaction Sync Sources',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Auto-capture payments even when bank SMS is delayed or missing.',
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                  const SizedBox(height: 16),

                  // 1. UPI / Bank Notification Listener
                  Card(
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: Colors.grey.shade200),
                    ),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: _notifAccessGranted ? Colors.green.shade50 : Colors.orange.shade50,
                        child: Icon(
                          Icons.notifications_active_outlined,
                          color: _notifAccessGranted ? Colors.green : Colors.orange,
                        ),
                      ),
                      title: const Text('UPI & Bank Notifications', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                      subtitle: Text(
                        _notifAccessGranted
                            ? 'Active • Listening to GPay, PhonePe, Paytm (${_notifTransactions.length} captured)'
                            : 'Tap Enable to catch GPay/PhonePe popups live',
                        style: const TextStyle(fontSize: 12),
                      ),
                      trailing: _notifAccessGranted
                          ? const Icon(Icons.check_circle, color: Colors.green)
                          : ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.deepPurpleAccent,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                              ),
                              onPressed: () async {
                                await NotificationListenerService.requestPermission();
                                await _checkAndStartNotificationListener();
                                setSheetState(() {});
                              },
                              child: const Text('Enable', style: TextStyle(fontSize: 12)),
                            ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // 2. Gmail Sync
                  Card(
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: Colors.grey.shade200),
                    ),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: _gmailAccount != null ? Colors.blue.shade50 : Colors.grey.shade100,
                        child: Icon(
                          Icons.mail_outline,
                          color: _gmailAccount != null ? Colors.blueAccent : Colors.grey,
                        ),
                      ),
                      title: const Text('Gmail Bank Alerts', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                      subtitle: Text(
                        _gmailAccount != null
                            ? '${_gmailAccount!.email} (${_gmailTransactions.length} alerts)'
                            : 'Connect Gmail to pull bank deduction emails',
                        style: const TextStyle(fontSize: 12),
                      ),
                      trailing: _isSyncingGmail
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.deepPurpleAccent,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                              ),
                              onPressed: () => _connectAndSyncGmail(sheetSetState: setSheetState),
                              child: Text(
                                _gmailAccount == null ? 'Connect' : 'Sync Now',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                    ),
                  ),
                  if (_gmailAccount != null)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () => _disconnectGmail(sheetSetState: setSheetState),
                        child: const Text('Disconnect Gmail', style: TextStyle(color: Colors.redAccent, fontSize: 12)),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _requestPermissionsAndStartSmsListener() async {
    try {
      final smsStatus = await Permission.sms.request();
      await Permission.notification.request();

      if (smsStatus.isGranted) {
        tel.Telephony.instance.listenIncomingSms(
          onNewMessage: (tel.SmsMessage message) async {
            final body = message.body ?? '';
            if (body.isEmpty) return;
            await _processIncomingSmsAndNotify(body, message.date);
            Future.delayed(const Duration(seconds: 2), () async {
              if (!mounted) return;
              await _loadPreferences();
              await _readAndParseSms();
            });
          },
          onBackgroundMessage: _backgroundSmsHandler,
          listenInBackground: true,
        );
      }
    } catch (_) {}
  }

  String _txnKey(Txn tx) {
    final dt = tx['date'] is DateTime
        ? (tx['date'] as DateTime).toIso8601String()
        : '${tx['date']}';
    final amt = (tx['amount'] ?? 0).toString();
    final baseMerchant = '${tx['merchant'] ?? ''}';
    final bodySnippet = '${tx['body'] ?? ''}';
    final bodyHash = bodySnippet.isEmpty ? 'manual' : bodySnippet.hashCode.toString();
    return '$dt|$amt|$baseMerchant|$bodyHash';
  }

  void _rebuildCombinedTransactions() {
    // Priority order: Manual (Cash & UPI Direct) > SMS > UPI Notification > Gmail
    final List<Txn> deduped = [..._manualTransactions];

    bool isDuplicate(Txn candidate) {
      final cAmt = (candidate['amount'] as num).toDouble();
      final cInc = (candidate['manualIsIncome'] ?? candidate['isIncome']) == true;
      final cDate = candidate['date'] as DateTime;
      final cTxnId = '${candidate['txnId'] ?? 'N/A'}';

      for (final existing in deduped) {
        if (existing['source'] == 'Cash' || existing['txnId'] == 'CASH') continue;
        final eTxnId = '${existing['txnId'] ?? 'N/A'}';
        if (cTxnId != 'N/A' &&
            cTxnId != 'UPI_DIRECT' &&
            eTxnId != 'N/A' &&
            eTxnId != 'UPI_DIRECT' &&
            cTxnId == eTxnId) {
          return true;
        }
        final eAmt = (existing['amount'] as num).toDouble();
        final eInc = (existing['manualIsIncome'] ?? existing['isIncome']) == true;
        final eDate = existing['date'] as DateTime;
        if (cInc == eInc &&
            (cAmt - eAmt).abs() < 0.01 &&
            cDate.difference(eDate).inMinutes.abs() <= 10) {
          return true;
        }
      }
      return false;
    }

    for (final tx in _smsTransactions) {
      if (!isDuplicate(tx)) deduped.add(tx);
    }
    for (final tx in _notifTransactions) {
      if (!isDuplicate(tx)) deduped.add(tx);
    }
    for (final tx in _gmailTransactions) {
      if (!isDuplicate(tx)) deduped.add(tx);
    }

    deduped.sort((a, b) => (b['date'] as DateTime).compareTo(a['date'] as DateTime));
    _allTransactions = deduped;
    _applySavedOverridesToTransactions();
  }

  Future<void> _saveTxnListPref(String prefKey, List<Txn> list) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final serializable = list.map((tx) {
        return {
          'amount': tx['amount'],
          'merchant': tx['merchant'],
          'manualMerchant': tx['manualMerchant'],
          'category': tx['category'],
          'date': (tx['date'] as DateTime).toIso8601String(),
          'body': tx['body'],
          'source': tx['source'] ?? 'SMS',
          'isIncome': tx['isIncome'],
          'isRecurring': tx['isRecurring'] ?? false,
          'txnId': tx['txnId'] ?? 'N/A',
          'manualTxnId': tx['manualTxnId'],
          'isFraud': tx['isFraud'] ?? false,
          'manualIsIncome': tx['manualIsIncome'],
          'manualCategory': tx['manualCategory'],
        };
      }).toList();
      await prefs.setString(prefKey, jsonEncode(serializable));
    } catch (_) {}
  }

  List<Txn> _decodeTxnListPref(String? raw, String defaultSource) {
    final List<Txn> result = [];
    if (raw == null || raw.isEmpty) return result;
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      for (final item in decoded) {
        if (item is Map) {
          final map = Txn.from(item);
          final parsedDate = DateTime.tryParse('${map['date'] ?? ''}') ?? DateTime.now();
          result.add({
            'amount': (map['amount'] as num?)?.toDouble() ?? 0.0,
            'merchant': '${map['merchant'] ?? 'Transaction'}',
            'manualMerchant': map['manualMerchant'],
            'category': '${map['category'] ?? 'General Expenses'}',
            'date': parsedDate,
            'body': '${map['body'] ?? ''}',
            'source': '${map['source'] ?? defaultSource}',
            'isIncome': map['isIncome'] == true,
            'isRecurring': map['isRecurring'] == true,
            'txnId': '${map['txnId'] ?? 'N/A'}',
            'manualTxnId': map['manualTxnId'],
            'isFraud': map['isFraud'] == true,
            'manualIsIncome': map['manualIsIncome'],
            'manualCategory': map['manualCategory'],
          });
        }
      }
    } catch (_) {}
    return result;
  }

  Future<void> _saveManualTransactionsPref() =>
      _saveTxnListPref(kManualTxnsPrefKey, _manualTransactions);

  Future<void> _saveYearlyAdjustmentsPref() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final Map<String, dynamic> encoded = {};
      _yearlyAdjustments.forEach((year, data) {
        encoded[year.toString()] = data;
      });
      await prefs.setString(kYearlyAdjustmentsPrefKey, jsonEncode(encoded));
    } catch (_) {}
  }

  void _showYearlyOverviewEditDialog(int year, double autoYearExpense) {
    final existing = _yearlyAdjustments[year];
    String mode = existing?['mode'] == 'override' ? 'override' : 'offset';
    final initialVal = (existing?['value'] as num?)?.toDouble();
    final controller = TextEditingController(
      text: initialVal != null ? initialVal.toStringAsFixed(0) : '',
    );

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text('Edit $year Yearly Overview'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Auto-tracked in $year: ₹${autoYearExpense.toStringAsFixed(0)}',
                      style: const TextStyle(fontSize: 13, color: Colors.black54),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            label: const Center(
                              child: Text('Add Past (+)', style: TextStyle(fontSize: 12)),
                            ),
                            selected: mode == 'offset',
                            selectedColor: Colors.indigo.shade50,
                            labelStyle: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: mode == 'offset' ? Colors.indigoAccent : Colors.black87,
                            ),
                            onSelected: (_) => setDialogState(() => mode = 'offset'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ChoiceChip(
                            label: const Center(
                              child: Text('Exact Total', style: TextStyle(fontSize: 12)),
                            ),
                            selected: mode == 'override',
                            selectedColor: Colors.indigo.shade50,
                            labelStyle: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: mode == 'override' ? Colors.indigoAccent : Colors.black87,
                            ),
                            onSelected: (_) => setDialogState(() => mode = 'override'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: controller,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        prefixText: '₹ ',
                        labelText: mode == 'offset'
                            ? 'Past / Missing Spend to Add'
                            : 'Total $year Spend Override',
                        hintText: mode == 'offset' ? 'e.g., 15000' : 'e.g., 45000',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                if (existing != null)
                  TextButton(
                    onPressed: () async {
                      setState(() => _yearlyAdjustments.remove(year));
                      await _saveYearlyAdjustmentsPref();
                      if (context.mounted) Navigator.pop(context);
                    },
                    child: const Text('Reset to Auto', style: TextStyle(color: Colors.redAccent)),
                  ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.deepPurpleAccent),
                  onPressed: () async {
                    final parsed = double.tryParse(controller.text.trim());
                    if (parsed == null || parsed < 0) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Enter a valid amount.')),
                      );
                      return;
                    }
                    setState(() {
                      if (mode == 'offset' && parsed == 0) {
                        _yearlyAdjustments.remove(year);
                      } else {
                        _yearlyAdjustments[year] = {
                          'mode': mode,
                          'value': parsed,
                        };
                      }
                    });
                    await _saveYearlyAdjustmentsPref();
                    if (context.mounted) Navigator.pop(context);
                  },
                  child: const Text('Save', style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _addQuickCashTransaction({
    required double amount,
    required String label,
    required String category,
    required bool isIncome,
  }) async {
    final now = DateTime.now();
    final cleanLabel = label.trim().isEmpty
        ? (isIncome ? 'Cash Received' : 'Cash Spend')
        : label.trim();

    final newCashTx = <String, dynamic>{
      'amount': amount,
      'merchant': cleanLabel,
      'manualMerchant': null,
      'category': category,
      'date': now,
      'body': 'Logged via Quick Cash ($cleanLabel)',
      'source': 'Cash',
      'isIncome': isIncome,
      'isRecurring': false,
      'txnId': 'CASH',
      'manualTxnId': null,
      'isFraud': false,
      'manualIsIncome': null,
      'manualCategory': null,
    };

    _manualTransactions.insert(0, newCashTx);
    await _saveManualTransactionsPref();

    if (mounted) {
      setState(() {
        _ensureYearAvailable(now.year);
        _selectedMonth = now.month;
        _selectedYear = now.year;
        _copilotMonth = now.month;
        _overviewYear = now.year;
        _rebuildCombinedTransactions();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${isIncome ? 'Added' : 'Logged'} ₹${amount.toStringAsFixed(0)} ($cleanLabel) under $category.',
          ),
        ),
      );
    }
  }

  void _showQuickCashSheet() {
    final amountController = TextEditingController();
    final labelController = TextEditingController();
    bool isIncome = false;
    String selectedCategory = _expenseCategories.first;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final activeCategories = isIncome ? _incomeCategories : _expenseCategories;
            if (!activeCategories.contains(selectedCategory)) {
              selectedCategory = activeCategories.first;
            }

            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                16,
                20,
                MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 14),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    const Text(
                      'Quick Cash Entry',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Log offline cash spends or receipts with no bank SMS.',
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            label: const Center(child: Text('Cash Expense')),
                            selected: !isIncome,
                            selectedColor: Colors.deepPurple.shade50,
                            labelStyle: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: !isIncome ? Colors.deepPurpleAccent : Colors.black87,
                            ),
                            onSelected: (_) => setSheetState(() {
                              isIncome = false;
                              selectedCategory = _expenseCategories.first;
                            }),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ChoiceChip(
                            label: const Center(child: Text('Cash Received')),
                            selected: isIncome,
                            selectedColor: Colors.green.shade50,
                            labelStyle: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: isIncome ? Colors.green.shade700 : Colors.black87,
                            ),
                            onSelected: (_) => setSheetState(() {
                              isIncome = true;
                              selectedCategory = _incomeCategories.first;
                            }),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: amountController,
                      autofocus: true,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Amount',
                        prefixText: '₹ ',
                        hintText: 'e.g., 50',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: labelController,
                      textCapitalization: TextCapitalization.words,
                      decoration: InputDecoration(
                        labelText: 'Place / Note (Optional)',
                        hintText: isIncome ? 'e.g., Cash from friend' : 'e.g., Auto, Vada Pav, Kirana',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: selectedCategory,
                      decoration: const InputDecoration(
                        labelText: 'Category',
                        border: OutlineInputBorder(),
                      ),
                      items: activeCategories
                          .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                          .toList(),
                      onChanged: (val) => setSheetState(() => selectedCategory = val!),
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.deepPurpleAccent,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        icon: const Icon(Icons.check_circle_outline),
                        label: const Text(
                          'Save Cash Entry',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                        ),
                        onPressed: () async {
                          final amt = double.tryParse(amountController.text.trim());
                          if (amt == null || amt <= 0) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Enter a valid cash amount.')),
                            );
                            return;
                          }
                          final note = labelController.text.trim();
                          final cat = selectedCategory;
                          final inc = isIncome;
                          if (context.mounted) Navigator.pop(context);
                          await _addQuickCashTransaction(
                            amount: amt,
                            label: note,
                            category: cat,
                            isIncome: inc,
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final savedBudget = prefs.getDouble(kBudgetPrefKey);
      final rawOverrides = prefs.getString(kTxnOverridesPrefKey);
      final rawPendingTags = prefs.getString(kPendingScanTagsPrefKey);
      final rawManualTxns = prefs.getString(kManualTxnsPrefKey);
      final rawNotifTxns = prefs.getString(kNotifTxnsPrefKey);
      final rawGmailTxns = prefs.getString(kGmailTxnsPrefKey);
      final rawYearlyAdj = prefs.getString(kYearlyAdjustmentsPrefKey);
      final rawRecentPayees = prefs.getString(kRecentUpiPayeesPrefKey);
      final savedUpiId = prefs.getString(kMyUpiIdPrefKey) ?? '';
      final savedUpiName = prefs.getString(kMyUpiNamePrefKey) ?? '';

      Map<String, Txn> parsedOverrides = {};
      if (rawOverrides != null && rawOverrides.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawOverrides) as Map<String, dynamic>;
          decoded.forEach((key, val) {
            if (val is Map) {
              parsedOverrides[key] = Txn.from(val);
            }
          });
        } catch (_) {}
      }

      final List<Txn> parsedPending = [];
      if (rawPendingTags != null && rawPendingTags.isNotEmpty) {
        try {
          final decodedList = jsonDecode(rawPendingTags) as List<dynamic>;
          final cutoff = DateTime.now().subtract(const Duration(hours: 24));
          for (final item in decodedList) {
            if (item is Map) {
              final map = Txn.from(item);
              final ts = DateTime.tryParse('${map['timestamp'] ?? ''}');
              if (ts != null && ts.isAfter(cutoff)) {
                parsedPending.add(map);
              }
            }
          }
        } catch (_) {}
      }

      final List<Payee> parsedRecentPayees = [];
      if (rawRecentPayees != null && rawRecentPayees.isNotEmpty) {
        try {
          final decodedList = jsonDecode(rawRecentPayees) as List<dynamic>;
          for (final item in decodedList) {
            if (item is Map) {
              parsedRecentPayees.add({
                'vpa': '${item['vpa'] ?? ''}',
                'name': '${item['name'] ?? ''}',
              });
            }
          }
        } catch (_) {}
      }

      final parsedManual = _decodeTxnListPref(rawManualTxns, 'Cash');
      final parsedNotif = _decodeTxnListPref(rawNotifTxns, 'UPI App');
      final parsedGmail = _decodeTxnListPref(rawGmailTxns, 'Gmail');

      final Map<int, Txn> parsedYearlyAdj = {};
      if (rawYearlyAdj != null && rawYearlyAdj.isNotEmpty) {
        try {
          final decodedAdj = jsonDecode(rawYearlyAdj) as Map<String, dynamic>;
          decodedAdj.forEach((key, val) {
            final yr = int.tryParse(key);
            if (yr != null && val is Map) {
              parsedYearlyAdj[yr] = Txn.from(val);
            }
          });
        } catch (_) {}
      }

      if (mounted) {
        setState(() {
          if (savedBudget != null && savedBudget > 0) {
            _monthlyBudget = savedBudget;
          }
          _myUpiId = savedUpiId;
          _myUpiName = savedUpiName;
          _recentUpiPayees = parsedRecentPayees;
          _savedOverrides = parsedOverrides;
          _pendingScanTags = parsedPending;
          _manualTransactions = parsedManual;
          _notifTransactions = parsedNotif;
          _gmailTransactions = parsedGmail;
          _yearlyAdjustments = parsedYearlyAdj;
          _rebuildCombinedTransactions();
        });
      }
    } catch (_) {}
  }

  Future<void> _saveBudgetPref(double budget) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(kBudgetPrefKey, budget);
    } catch (_) {}
  }

  Future<void> _saveMyUpiPrefs(String vpa, String name) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kMyUpiIdPrefKey, vpa);
      await prefs.setString(kMyUpiNamePrefKey, name);
    } catch (_) {}
    if (mounted) {
      setState(() {
        _myUpiId = vpa;
        _myUpiName = name;
      });
    }
  }

  Future<void> _persistTransactionOverride(Txn tx) async {
    final overrideData = {
      'manualMerchant': tx['manualMerchant'],
      'manualIsIncome': tx['manualIsIncome'],
      'manualCategory': tx['manualCategory'],
      'manualTxnId': tx['manualTxnId'],
      'isFraud': tx['isFraud'] ?? false,
    };
    final key = _txnKey(tx);
    final bodyKey = _smsBodyKey('${tx['body'] ?? ''}', (tx['amount'] as num).toDouble());
    _savedOverrides[key] = overrideData;
    _savedOverrides[bodyKey] = overrideData;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kTxnOverridesPrefKey, jsonEncode(_savedOverrides));
    } catch (_) {}
    if (tx['source'] == 'Cash' || tx['source'] == 'UPI Direct') {
      await _saveManualTransactionsPref();
    }
  }

  Future<void> _savePendingScanTag(
    String merchant,
    String category,
    double amount, {
    bool isIncome = false,
  }) async {
    _pendingScanTags.add({
      'merchant': merchant,
      'category': category,
      'amount': amount,
      'isIncome': isIncome,
      'timestamp': DateTime.now().toIso8601String(),
    });
    await _savePendingScanTagsPref();
  }

  Future<void> _savePendingScanTagsPref() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kPendingScanTagsPrefKey, jsonEncode(_pendingScanTags));
    } catch (_) {}
  }

  void _applySavedOverridesToTransactions() {
    for (final tx in _allTransactions) {
      final bodyKey = _smsBodyKey('${tx['body'] ?? ''}', (tx['amount'] as num).toDouble());
      final override = _savedOverrides[_txnKey(tx)] ?? _savedOverrides[bodyKey];
      if (override != null) {
        if (override['manualMerchant'] != null) {
          tx['manualMerchant'] = override['manualMerchant'];
        }
        if (override['manualIsIncome'] != null) {
          tx['manualIsIncome'] = override['manualIsIncome'];
        }
        if (override['manualCategory'] != null) {
          tx['manualCategory'] = override['manualCategory'];
        }
        if (override['manualTxnId'] != null) {
          tx['manualTxnId'] = override['manualTxnId'];
        }
        tx['isFraud'] = override['isFraud'] ?? false;
      }
    }
  }

  Future<void> _matchPendingScanTags() async {
    if (_pendingScanTags.isEmpty) return;

    bool anyMatched = false;
    final List<Txn> remainingTags = [];

    for (final pending in _pendingScanTags) {
      final pendingIsIncome = pending['isIncome'] == true;
      final pendingAmt = (pending['amount'] as num?)?.toDouble() ?? 0.0;
      final pendingTime = DateTime.tryParse('${pending['timestamp'] ?? ''}');
      if (pendingTime == null) continue;

      Txn? matchedTx;
      for (final tx in _allTransactions) {
        final isInc = (tx['manualIsIncome'] ?? tx['isIncome']) == true;
        if (isInc != pendingIsIncome) continue;
        if (tx['manualCategory'] != null) continue;

        final txAmt = (tx['amount'] as num?)?.toDouble() ?? 0.0;
        final txDate = tx['date'] as DateTime;
        final diffMinutes = txDate.difference(pendingTime).inMinutes;

        if ((txAmt - pendingAmt).abs() < 0.01 && diffMinutes >= -2 && diffMinutes <= 15) {
          matchedTx = tx;
          break;
        }
      }

      if (matchedTx != null) {
        matchedTx['manualCategory'] = pending['category'];
        final pendingMerchant = '${pending['merchant'] ?? ''}'.trim();
        if (pendingMerchant.isNotEmpty) {
          matchedTx['manualMerchant'] = pendingMerchant;
        }
        await _persistTransactionOverride(matchedTx);
        anyMatched = true;
      } else {
        remainingTags.add(pending);
      }
    }

    if (anyMatched) {
      _pendingScanTags = remainingTags;
      await _savePendingScanTagsPref();
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('QR payment matched and auto-tagged!')),
        );
      }
    }
  }

  Future<void> _readAndParseSms() async {
    try {
      final status = await Permission.sms.request();
      if (status.isGranted) {
        final messages = await _query.querySms(kinds: [SmsQueryKind.inbox]);
        final List<Txn> tempTransactions = [];

        for (var msg in messages) {
          final body = msg.body ?? '';
          final parsed = _parseSmsBodyToTxn(body, msg.date ?? DateTime.now(), source: 'SMS');
          if (parsed != null) {
            tempTransactions.add(parsed);
          }
        }

        if (mounted) {
          setState(() {
            _smsTransactions = tempTransactions;
            _rebuildCombinedTransactions();
          });
        }
        await _matchPendingScanTags();
        _handlePendingNotificationEdit();
      } else if (mounted) {
        setState(() {
          _rebuildCombinedTransactions();
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _rebuildCombinedTransactions();
        });
      }
    }
  }

  Future<File> _createQrPngFile(
    String upiData, {
    String fileName = 'fintracker_pay_qr.png',
  }) async {
    const double size = 600;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    canvas.drawRect(
      const Rect.fromLTWH(0, 0, size, size),
      Paint()..color = Colors.white,
    );

    final painter = QrPainter(
      data: upiData,
      version: QrVersions.auto,
      gapless: true,
    );
    const double padding = 40;
    canvas.translate(padding, padding);
    painter.paint(canvas, const Size(size - padding * 2, size - padding * 2));

    final picture = recorder.endRecording();
    final img = await picture.toImage(size.toInt(), size.toInt());
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);

    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}/$fileName');
    await file.writeAsBytes(byteData!.buffer.asUint8List());
    return file;
  }

  String _buildMyUpiUri({
    required String vpa,
    required String name,
    double? amount,
    String? note,
  }) {
    final params = <String, String>{
      'pa': vpa.trim(),
      'cu': 'INR',
    };
    final cleanName = name.trim();
    if (cleanName.isNotEmpty) {
      params['pn'] = cleanName;
    }
    if (amount != null && amount > 0) {
      params['am'] = amount.toStringAsFixed(2);
    }
    final cleanNote = (note ?? '').replaceAll('&', 'and').trim();
    if (cleanNote.isNotEmpty) {
      params['tn'] = cleanNote;
    }
    return Uri(scheme: 'upi', host: 'pay', queryParameters: params)
        .toString()
        .replaceAll('+', '%20');
  }

  void _showMyQrSheet() {
    final upiController = TextEditingController(text: _myUpiId);
    final nameController = TextEditingController(text: _myUpiName);
    final amountController = TextEditingController();
    final noteController = TextEditingController();
    String selectedIncomeCategory = 'Money Received';
    bool isEditingUpi = _myUpiId.isEmpty;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final parsedAmt = double.tryParse(amountController.text.trim());
            final validAmt = (parsedAmt != null && parsedAmt > 0) ? parsedAmt : null;
            final currentVpa = _myUpiId.trim();
            final currentName = _myUpiName.trim();
            final qrPayload = currentVpa.isNotEmpty
                ? _buildMyUpiUri(
                    vpa: currentVpa,
                    name: currentName,
                    amount: validAmt,
                    note: noteController.text,
                  )
                : '';

            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                16,
                20,
                MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 14),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          isEditingUpi ? 'Setup My Receive QR' : 'My UPI Receive QR',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        if (!isEditingUpi)
                          TextButton.icon(
                            onPressed: () => setSheetState(() {
                              upiController.text = _myUpiId;
                              nameController.text = _myUpiName;
                              isEditingUpi = true;
                            }),
                            icon: const Icon(Icons.edit, size: 16, color: Colors.deepPurpleAccent),
                            label: const Text('Edit UPI', style: TextStyle(color: Colors.deepPurpleAccent)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (isEditingUpi) ...[
                      const Text(
                        'Save your UPI ID once so anyone can scan your screen with PhonePe, GPay, or Paytm.',
                        style: TextStyle(fontSize: 13, color: Colors.black54),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: upiController,
                        keyboardType: TextInputType.emailAddress,
                        decoration: const InputDecoration(
                          labelText: 'Your UPI ID (required)',
                          hintText: 'e.g., name@ybl or 9876543210@axl',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: nameController,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                          labelText: 'Bank Account Name (optional)',
                          hintText: 'Leave blank or match your real bank name',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.deepPurpleAccent,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          icon: const Icon(Icons.check),
                          label: const Text('Save & Show My QR', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                          onPressed: () async {
                            final vpa = upiController.text.trim();
                            final parts = vpa.split('@');
                            if (parts.length != 2 || parts[0].isEmpty || parts[1].isEmpty || vpa.contains(' ')) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Enter a valid UPI ID like yourname@ybl')),
                              );
                              return;
                            }
                            await _saveMyUpiPrefs(vpa, nameController.text.trim());
                            setSheetState(() => isEditingUpi = false);
                          },
                        ),
                      ),
                    ] else ...[
                      Center(
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: Colors.deepPurple.shade100, width: 1.5),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.deepPurple.withOpacity(0.08),
                                blurRadius: 16,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Column(
                            children: [
                              QrImageView(
                                data: qrPayload,
                                version: QrVersions.auto,
                                size: 210,
                                backgroundColor: Colors.white,
                                gapless: true,
                              ),
                              const SizedBox(height: 8),
                              if (currentName.isNotEmpty)
                                Text(
                                  currentName,
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                ),
                              Text(
                                currentVpa,
                                style: const TextStyle(fontSize: 13, color: Colors.black54),
                              ),
                              if (validAmt != null)
                                Container(
                                  margin: const EdgeInsets.only(top: 8),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.green.shade50,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    'Requesting ₹${validAmt.toStringAsFixed(validAmt.truncateToDouble() == validAmt ? 0 : 2)}',
                                    style: const TextStyle(
                                      color: Colors.green,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: amountController,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              onChanged: (_) => setSheetState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Amount (Optional)',
                                prefixText: '₹ ',
                                hintText: 'Open',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: noteController,
                              onChanged: (_) => setSheetState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Note (Optional)',
                                hintText: 'e.g., Dinner split',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (validAmt != null) ...[
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          value: selectedIncomeCategory,
                          decoration: const InputDecoration(
                            labelText: 'Auto-Tag Incoming Credit As',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          items: _incomeCategories
                              .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                              .toList(),
                          onChanged: (val) => setSheetState(() => selectedIncomeCategory = val!),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: TextButton.icon(
                            style: TextButton.styleFrom(
                              backgroundColor: Colors.green.shade50,
                              foregroundColor: Colors.green.shade700,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            icon: const Icon(Icons.bolt, size: 18),
                            label: Text(
                              'Arm Auto-Tag for ₹${validAmt.toStringAsFixed(0)} Credit',
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            onPressed: () async {
                              await _savePendingScanTag(
                                noteController.text.trim(),
                                selectedIncomeCategory,
                                validAmt,
                                isIncome: true,
                              );
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Armed! Incoming ₹${validAmt.toStringAsFixed(0)} credit will auto-tag as $selectedIncomeCategory.',
                                    ),
                                  ),
                                );
                              }
                            },
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.deepPurpleAccent,
                                side: const BorderSide(color: Colors.deepPurpleAccent),
                                minimumSize: const Size(0, 46),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                              icon: const Icon(Icons.download, size: 18),
                              label: const Text('Save QR', style: TextStyle(fontWeight: FontWeight.bold)),
                              onPressed: () async {
                                if (validAmt != null) {
                                  await _savePendingScanTag(
                                    noteController.text.trim(),
                                    selectedIncomeCategory,
                                    validAmt,
                                    isIncome: true,
                                  );
                                }
                                try {
                                  final file = await _createQrPngFile(
                                    qrPayload,
                                    fileName: 'fintracker_my_qr.png',
                                  );
                                  await Gal.putImage(file.path);
                                  if (context.mounted) Navigator.pop(context);
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Your UPI QR saved to Gallery!')),
                                    );
                                  }
                                } catch (e) {
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Could not save QR: $e')),
                                    );
                                  }
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.deepPurpleAccent,
                                foregroundColor: Colors.white,
                                minimumSize: const Size(0, 46),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                              icon: const Icon(Icons.share, size: 18),
                              label: const Text('Share QR', style: TextStyle(fontWeight: FontWeight.bold)),
                              onPressed: () async {
                                if (validAmt != null) {
                                  await _savePendingScanTag(
                                    noteController.text.trim(),
                                    selectedIncomeCategory,
                                    validAmt,
                                    isIncome: true,
                                  );
                                }
                                final file = await _createQrPngFile(
                                  qrPayload,
                                  fileName: 'fintracker_my_qr.png',
                                );
                                if (context.mounted) Navigator.pop(context);
                                final shareText = validAmt != null
                                    ? 'Scan to pay ₹${validAmt.toStringAsFixed(0)} ($currentVpa)'
                                    : 'Scan to pay via UPI ($currentVpa)';
                                await Share.shareXFiles([XFile(file.path)], text: shareText);
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openScanAndPay() async {
    final camStatus = await Permission.camera.request();
    if (!camStatus.isGranted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Camera permission is required to scan UPI QR codes.')),
        );
      }
      return;
    }

    if (!mounted) return;
    final scannedRaw = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const QrScannerScreen()),
    );

    if (scannedRaw == null || !scannedRaw.trim().toLowerCase().startsWith('upi://pay')) {
      if (scannedRaw != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Not a valid UPI QR code.')),
        );
      }
      return;
    }

    final cleanRaw = scannedRaw.trim();
    final uri = Uri.parse(cleanRaw);
    final vpa = uri.queryParameters['pa'] ?? '';
    final rawName = uri.queryParameters['pn'] ?? vpa.split('@').first;
    final prefilledAmount = uri.queryParameters['am'] ?? '';

    if (!mounted) return;
    _showCategoryFirstPaySheet(
      rawQr: cleanRaw,
      vpa: vpa,
      initialMerchant: rawName,
      initialAmount: prefilledAmount,
    );
  }

  void _showCategoryFirstPaySheet({
    required String rawQr,
    required String vpa,
    required String initialMerchant,
    required String initialAmount,
  }) {
    final merchantController = TextEditingController(text: initialMerchant);
    final amountController = TextEditingController(text: initialAmount);
    String selectedCategory = _expenseCategories.first;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(context).viewInsets.bottom + 24),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Category-First Scan & Pay', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    Text('UPI ID: $vpa', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    const SizedBox(height: 16),
                    TextField(
                      controller: merchantController,
                      decoration: const InputDecoration(
                        labelText: 'Merchant / Payee Name',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: amountController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Amount',
                        prefixText: '₹ ',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: selectedCategory,
                      decoration: const InputDecoration(
                        labelText: 'Tag Category Before Paying',
                        border: OutlineInputBorder(),
                      ),
                      items: _expenseCategories
                          .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                          .toList(),
                      onChanged: (val) => setSheetState(() => selectedCategory = val!),
                    ),
                    const SizedBox(height: 18),
                    // Primary: Direct App-to-App UPI Intent
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.deepPurpleAccent,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        icon: const Icon(Icons.bolt),
                        label: const Text('Pay Directly via UPI App', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                        onPressed: () async {
                          final amtText = amountController.text.trim();
                          final merchant = merchantController.text.trim().isEmpty
                              ? initialMerchant
                              : merchantController.text.trim();
                          final parsedAmt = double.tryParse(amtText);

                          if (parsedAmt == null || parsedAmt <= 0) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Enter a valid amount first.')),
                            );
                            return;
                          }

                          if (context.mounted) Navigator.pop(context);
                          await _launchDirectUpiPayment(
                            vpa: vpa,
                            merchant: merchant,
                            amount: parsedAmt,
                            category: selectedCategory,
                            signedRawQr: rawQr,
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Fallback: Save QR to Gallery & Open PhonePe
                    SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.deepPurpleAccent,
                          side: const BorderSide(color: Colors.deepPurpleAccent),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        icon: const Icon(Icons.qr_code_2, size: 18),
                        label: const Text('Fallback: Save QR & Open PhonePe', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                        onPressed: () async {
                          final amtText = amountController.text.trim();
                          final merchant = merchantController.text.trim().isEmpty
                              ? initialMerchant
                              : merchantController.text.trim();
                          final parsedAmt = double.tryParse(amtText);

                          if (parsedAmt == null || parsedAmt <= 0) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Enter a valid amount first.')),
                            );
                            return;
                          }

                          await _savePendingScanTag(merchant, selectedCategory, parsedAmt, isIncome: false);

                          final originalUri = Uri.parse(rawQr);
                          final qrPayload = originalUri.queryParameters.containsKey('sign')
                              ? rawQr
                              : Uri(
                                  scheme: 'upi',
                                  host: 'pay',
                                  queryParameters: {
                                    'pa': vpa,
                                    'pn': merchant,
                                    'am': parsedAmt.toStringAsFixed(2),
                                    'cu': 'INR',
                                  },
                                ).toString().replaceAll('+', '%20');

                          try {
                            final qrFile = await _createQrPngFile(qrPayload);
                            await Gal.putImage(qrFile.path);
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Could not save QR to Gallery: $e')),
                              );
                            }
                            return;
                          }

                          if (context.mounted) Navigator.pop(context);

                          final opened = await launchUrl(
                            Uri.parse('phonepe://'),
                            mode: LaunchMode.externalApplication,
                          );
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  opened
                                      ? 'QR saved! In PhonePe, tap Scan → Gallery and pick the newest QR.'
                                      : 'QR saved to Gallery! Open your UPI app → Scan → Gallery to pay.',
                                ),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  String _resolveSubscriptionSource(Txn tx) {
    if (tx['manualMerchant'] != null && tx['manualMerchant'].toString().trim().isNotEmpty) {
      return tx['manualMerchant'].toString().trim();
    }
    final combined = '${tx['merchant'] ?? ''} ${tx['body'] ?? ''}'.toLowerCase();
    if (combined.contains('saavn') || combined.contains('jiosaavn')) return 'JioSaavn';
    if (combined.contains('spotify')) return 'Spotify';
    if (combined.contains('netflix')) return 'Netflix';
    if (combined.contains('youtube')) return 'YouTube';
    if (combined.contains('prime')) return 'Prime Video';
    if (combined.contains('hotstar')) return 'JioHotstar';
    if (combined.contains('airtel')) return 'Airtel';
    if (combined.contains('jio')) return 'Jio';
    if (combined.contains('chatgpt') || combined.contains('openai')) return 'ChatGPT';
    if (combined.contains('canva')) return 'Canva';

    final rawMerchant = (tx['merchant'] ?? 'AutoPay').toString().trim();
    return rawMerchant.isEmpty ? 'AutoPay' : rawMerchant;
  }

  IconData _getCategoryIcon(String category) {
    switch (category) {
      case 'Salary & Stipend': return Icons.work;
      case 'Cashback & Rewards': return Icons.card_giftcard;
      case 'Refunds & Reversals': return Icons.replay;
      case 'Wallet Top-ups': return Icons.account_balance_wallet;
      case 'Money Received': return Icons.person_add;
      case 'Other Income': return Icons.attach_money;
      case 'Food & Dining': return Icons.fastfood;
      case 'Groceries & Essentials': return Icons.shopping_cart;
      case 'Travel & Transport': return Icons.train;
      case 'Housing & Maintenance': return Icons.home;
      case 'Tech & Gadgets': return Icons.devices;
      case 'Education & Learning': return Icons.school;
      case 'Entertainment & Digital': return Icons.subscriptions;
      case 'Utilities & Payments': return Icons.bolt;
      case 'Banking & Finance': return Icons.account_balance;
      case 'Health & Medical': return Icons.medical_services;
      case 'Shopping & Retail': return Icons.shopping_bag;
      case 'Personal & Transfers': return Icons.people_alt;
      default: return Icons.receipt;
    }
  }

  Future<void> _generateAndSavePDF(List<Txn> filteredList) async {
    if (filteredList.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No transactions to export for this month (check your search filter).'),
          ),
        );
      }
      return;
    }

    double totalSpent = 0;
    double totalReceived = 0;

    final rows = filteredList.map((tx) {
      final dt = tx['date'] is DateTime ? tx['date'] as DateTime : DateTime.now();
      final dateStr = DateFormat('dd MMM yyyy').format(dt);
      final isInc = (tx['manualIsIncome'] ?? tx['isIncome']) == true;
      final amt = (tx['amount'] as num?)?.toDouble() ?? 0.0;

      if (isInc) {
        totalReceived += amt;
      } else {
        totalSpent += amt;
      }

      final type = isInc ? '+' : '-';
      final displayTxnId = _sanitizePdfText('${tx['manualTxnId'] ?? tx['txnId'] ?? 'N/A'}');
      final displayMerchant = _sanitizePdfText('${tx['manualMerchant'] ?? tx['merchant'] ?? 'Transaction'}');
      final fraudTag = (tx['isFraud'] == true) ? ' [FRAUD]' : '';
      final cat = _sanitizePdfText('${tx['manualCategory'] ?? tx['category'] ?? 'General'}');

      return <String>[
        dateStr,
        '$displayMerchant$fraudTag',
        cat,
        displayTxnId,
        '$type Rs. ${amt.toStringAsFixed(0)}',
      ];
    }).toList();

    final pdf = pw.Document();
    pdf.addPage(
      pw.MultiPage(
        build: (pw.Context context) => [
          pw.Text(
            'Financial Report: $_selectedMonth/$_selectedYear',
            style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 6),
          pw.Text(
            'Transactions: ${rows.length}   |   Spent: Rs. ${totalSpent.toStringAsFixed(0)}   |   Received: Rs. ${totalReceived.toStringAsFixed(0)}',
            style: const pw.TextStyle(fontSize: 11),
          ),
          pw.SizedBox(height: 16),
          pw.Table.fromTextArray(
            headers: const ['Date', 'Merchant', 'Category', 'Txn ID', 'Amount'],
            data: rows,
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10),
            cellStyle: const pw.TextStyle(fontSize: 9),
          ),
        ],
      ),
    );

    try {
      final output = await getTemporaryDirectory();
      final file = File('${output.path}/Financial_Report_${_selectedMonth}_$_selectedYear.pdf');
      await file.writeAsBytes(await pdf.save());

      await Share.shareXFiles(
        [XFile(file.path)],
        text: 'FinTracker Financial Report ($_selectedMonth/$_selectedYear)',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error sharing PDF: $e')),
        );
      }
    }
  }

  void _showBudgetDialog() {
    final controller = TextEditingController(text: _monthlyBudget.toStringAsFixed(0));
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Set Monthly Budget'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(prefixText: '₹ ', hintText: 'e.g., 5000'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.deepPurpleAccent),
            onPressed: () {
              final val = double.tryParse(controller.text.trim());
              if (val != null && val > 0) {
                setState(() => _monthlyBudget = val);
                _saveBudgetPref(val);
              }
              Navigator.pop(context);
            },
            child: const Text('Save', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _showEditTransactionDialog(Txn tx, Function refreshState) {
    TextEditingController merchantController = TextEditingController(text: '${tx['manualMerchant'] ?? tx['merchant'] ?? ''}');
    TextEditingController txnController = TextEditingController(text: '${tx['manualTxnId'] ?? (tx['txnId'] == 'N/A' ? '' : (tx['txnId'] ?? ''))}');
    bool currentIsIncome = (tx['manualIsIncome'] ?? tx['isIncome']) == true;
    String currentCategory = '${tx['manualCategory'] ?? tx['category'] ?? 'General Expenses'}';

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final activeList = currentIsIncome ? _incomeCategories : _expenseCategories;
            final safeCategory = activeList.contains(currentCategory)
                ? currentCategory
                : (currentIsIncome ? 'Other Income' : 'General Expenses');

            return AlertDialog(
              title: const Text('Edit Transaction'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Merchant / Name', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    TextField(
                      controller: merchantController,
                      decoration: const InputDecoration(hintText: 'e.g., Vada Pav Stall, Auto'),
                    ),
                    const SizedBox(height: 15),
                    const Text('Transaction Type', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    Row(
                      children: [
                        Expanded(
                          child: RadioListTile<bool>(
                            title: const Text('Expense', style: TextStyle(fontSize: 14)),
                            value: false,
                            groupValue: currentIsIncome,
                            onChanged: (val) => setDialogState(() {
                              currentIsIncome = val!;
                              currentCategory = 'Personal & Transfers';
                            }),
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                        Expanded(
                          child: RadioListTile<bool>(
                            title: const Text('Income', style: TextStyle(fontSize: 14)),
                            value: true,
                            groupValue: currentIsIncome,
                            onChanged: (val) => setDialogState(() {
                              currentIsIncome = val!;
                              currentCategory = 'Money Received';
                            }),
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(currentIsIncome ? 'Income Source' : 'Category', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    DropdownButton<String>(
                      isExpanded: true,
                      value: safeCategory,
                      items: activeList.map((c) => DropdownMenuItem(value: c, child: Text(c, style: const TextStyle(fontSize: 14)))).toList(),
                      onChanged: (val) => setDialogState(() => currentCategory = val!),
                    ),
                    const SizedBox(height: 15),
                    const Text('Transaction ID', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    TextField(
                      controller: txnController,
                      decoration: const InputDecoration(hintText: 'Paste UPI Ref from PhonePe/GPay'),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.deepPurpleAccent),
                  onPressed: () {
                    refreshState(() {
                      tx['manualMerchant'] = merchantController.text.trim().isEmpty ? null : merchantController.text.trim();
                      tx['manualIsIncome'] = currentIsIncome;
                      tx['manualCategory'] = safeCategory;
                      tx['manualTxnId'] = txnController.text.trim().isEmpty ? null : txnController.text.trim();
                    });
                    _persistTransactionOverride(tx);
                    Navigator.pop(context);
                  },
                  child: const Text('Save', style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildFilterHeader({required VoidCallback onExport, bool showExport = false}) {
    _ensureYearAvailable(_selectedYear);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          DropdownButton<int>(
            value: _selectedMonth,
            isDense: true,
            items: List.generate(12, (index) {
              return DropdownMenuItem(
                value: index + 1,
                child: Text(
                  DateFormat('MMM').format(DateTime(0, index + 1)),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              );
            }),
            onChanged: (val) => setState(() {
              _selectedMonth = val!;
              _copilotMonth = val;
            }),
            underline: const SizedBox(),
          ),
          const SizedBox(width: 4),
          DropdownButton<int>(
            value: _selectedYear,
            isDense: true,
            items: _availableYears
                .map((year) => DropdownMenuItem(
                      value: year,
                      child: Text(year.toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
                    ))
                .toList(),
            onChanged: (val) => setState(() {
              _selectedYear = val!;
              _overviewYear = val;
            }),
            underline: const SizedBox(),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        Icons.cloud_sync_outlined,
                        color: (_notifAccessGranted || _gmailAccount != null)
                            ? Colors.green
                            : Colors.deepPurpleAccent,
                      ),
                      tooltip: 'Sync UPI Notifications & Gmail',
                      onPressed: _showSyncSourcesSheet,
                    ),
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.send_to_mobile, size: 15, color: Colors.white),
                      label: const Text('Pay UPI', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11, color: Colors.white)),
                      backgroundColor: Colors.deepPurpleAccent,
                      side: BorderSide.none,
                      onPressed: () => _showPayViaUpiSheet(),
                    ),
                    const SizedBox(width: 6),
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.payments_outlined, size: 15, color: Colors.deepPurpleAccent),
                      label: const Text('+ Cash', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11, color: Colors.deepPurpleAccent)),
                      backgroundColor: Colors.white,
                      side: BorderSide(color: Colors.deepPurple.shade100),
                      onPressed: _showQuickCashSheet,
                    ),
                    if (showExport) ...[
                      const SizedBox(width: 2),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.picture_as_pdf, color: Colors.redAccent),
                        tooltip: 'Export PDF',
                        onPressed: onExport,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openCategoryPage(String categoryName, List<Txn> categoryTransactions, double totalAmount, bool isIncome) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => CategoryDetailScreen(
          categoryName: categoryName,
          categoryTotal: totalAmount,
          transactions: categoryTransactions,
          icon: _getCategoryIcon(categoryName),
          isIncome: isIncome,
          month: _selectedMonth,
          year: _selectedYear,
          onEditTxn: _showEditTransactionDialog,
          onPersistTxn: _persistTransactionOverride,
        ),
      ),
    ).then((_) => setState(() {}));
  }

  Widget _buildDashboard() {
    List<Txn> filteredTxs = _allTransactions.where((tx) {
      return tx['date'].month == _selectedMonth && tx['date'].year == _selectedYear;
    }).toList();

    double totalExpense = filteredTxs.where((tx) => !((tx['manualIsIncome'] ?? tx['isIncome']) == true)).fold(0.0, (sum, item) => sum + (item['amount'] as num).toDouble());
    double totalIncome = filteredTxs.where((tx) => (tx['manualIsIncome'] ?? tx['isIncome']) == true).fold(0.0, (sum, item) => sum + (item['amount'] as num).toDouble());

    Map<String, double> categoryTotals = {};
    Map<String, double> expenseCategoryTotals = {};
    for (var tx in filteredTxs) {
      final cat = '${tx['manualCategory'] ?? tx['category']}';
      final isInc = (tx['manualIsIncome'] ?? tx['isIncome']) == true;
      final amt = (tx['amount'] as num).toDouble();
      categoryTotals[cat] = (categoryTotals[cat] ?? 0.0) + amt;
      if (!isInc) {
        expenseCategoryTotals[cat] = (expenseCategoryTotals[cat] ?? 0.0) + amt;
      }
    }

    List<PieChartSectionData> chartSections = [];
    expenseCategoryTotals.forEach((key, value) {
      if (totalExpense > 0) {
        final color = HSLColor.fromAHSL(1.0, (key.hashCode % 360).toDouble(), 0.7, 0.6).toColor();
        chartSections.add(
          PieChartSectionData(
            value: value,
            title: '${(value / totalExpense * 100).toStringAsFixed(0)}%',
            color: color,
            radius: 50,
            titleStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
          ),
        );
      }
    });

    final activeCategories = categoryTotals.entries.toList();
    activeCategories.sort((a, b) => b.value.compareTo(a.value));

    return SafeArea(
      child: Column(
        children: [
          _buildFilterHeader(onExport: () {}, showExport: false),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Colors.deepPurpleAccent, Color(0xFFB388FF)]),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [BoxShadow(color: Colors.purpleAccent.withOpacity(0.3), blurRadius: 15, offset: const Offset(0, 8))],
            ),
            child: Column(
              children: [
                Text('${DateFormat('MMMM yyyy').format(DateTime(_selectedYear, _selectedMonth))} Summary', style: const TextStyle(color: Colors.white70, fontSize: 16)),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Spent', style: TextStyle(color: Colors.white70)),
                        Text('₹${totalExpense.toStringAsFixed(0)}', style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        const Text('Received', style: TextStyle(color: Colors.white70)),
                        Text('₹${totalIncome.toStringAsFixed(0)}', style: const TextStyle(color: Colors.greenAccent, fontSize: 24, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white.withOpacity(0.18),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    icon: const Icon(Icons.bolt, size: 18),
                    label: const Text('Pay via UPI (Auto-Log App-to-App)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    onPressed: () => _showPayViaUpiSheet(),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  if (chartSections.isNotEmpty) SizedBox(
                    height: 200,
                    child: PieChart(PieChartData(sections: chartSections, centerSpaceRadius: 50, sectionsSpace: 2)),
                  ),
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Align(alignment: Alignment.centerLeft, child: Text('Category Breakdown', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
                  ),
                  if (activeCategories.isEmpty)
                    const Padding(padding: EdgeInsets.all(20), child: Text("No transactions for this month.", style: TextStyle(color: Colors.grey))),
                  ...activeCategories.map((cat) {
                    List<Txn> catTxs = filteredTxs.where((tx) => (tx['manualCategory'] ?? tx['category']) == cat.key).toList();
                    bool isIncomeOnly = catTxs.isNotEmpty && catTxs.every((tx) => (tx['manualIsIncome'] ?? tx['isIncome']) == true);
                    return Card(
                      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15), side: BorderSide(color: Colors.grey.shade200)),
                      child: ListTile(
                        onTap: () => _openCategoryPage(cat.key, catTxs, cat.value, isIncomeOnly),
                        leading: CircleAvatar(
                          backgroundColor: isIncomeOnly ? Colors.green.shade50 : HSLColor.fromAHSL(1.0, (cat.key.hashCode % 360).toDouble(), 0.7, 0.9).toColor(),
                          child: Icon(_getCategoryIcon(cat.key), color: isIncomeOnly ? Colors.green : HSLColor.fromAHSL(1.0, (cat.key.hashCode % 360).toDouble(), 0.7, 0.4).toColor()),
                        ),
                        title: Text(cat.key, style: const TextStyle(fontWeight: FontWeight.bold)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('${isIncomeOnly ? '+' : ''}₹${cat.value.toStringAsFixed(0)}', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: isIncomeOnly ? Colors.green : Colors.black87)),
                            const SizedBox(width: 8),
                            const Icon(Icons.chevron_right, color: Colors.grey),
                          ],
                        ),
                      ),
                    );
                  }),
                  const SizedBox(height: 80),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoriesTab() {
    List<Txn> filteredTxs = _allTransactions.where((tx) {
      return tx['date'].month == _selectedMonth && tx['date'].year == _selectedYear;
    }).toList();

    final pureIncomeCategories = _incomeCategories.where((c) => !_expenseCategories.contains(c)).toList();

    Widget buildCategoryTile(String catName, bool isIncomeSection) {
      List<Txn> catTxs = filteredTxs.where((tx) => (tx['manualCategory'] ?? tx['category']) == catName).toList();
      double total = catTxs.fold(0.0, (sum, item) => sum + (item['amount'] as num).toDouble());
      bool isGreen = isIncomeSection || (catTxs.isNotEmpty && catTxs.every((tx) => (tx['manualIsIncome'] ?? tx['isIncome']) == true));

      return Card(
        margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15), side: BorderSide(color: Colors.grey.shade200)),
        child: ListTile(
          onTap: () => _openCategoryPage(catName, catTxs, total, isGreen),
          leading: CircleAvatar(
            backgroundColor: isGreen ? Colors.green.shade50 : HSLColor.fromAHSL(1.0, (catName.hashCode % 360).toDouble(), 0.7, 0.9).toColor(),
            child: Icon(_getCategoryIcon(catName), color: isGreen ? Colors.green : HSLColor.fromAHSL(1.0, (catName.hashCode % 360).toDouble(), 0.7, 0.4).toColor()),
          ),
          title: Text(catName, style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text(
            catTxs.isEmpty ? 'No transactions' : '${catTxs.length} transaction${catTxs.length == 1 ? '' : 's'}',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${(isGreen && total > 0) ? '+' : ''}₹${total.toStringAsFixed(0)}',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: total == 0 ? Colors.grey : (isGreen ? Colors.green : Colors.black87)),
              ),
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right, color: Colors.grey),
            ],
          ),
        ),
      );
    }

    return SafeArea(
      child: Column(
        children: [
          _buildFilterHeader(onExport: () {}, showExport: false),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 10, 20, 8),
                    child: Text('Expense & Finance Categories', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.black87)),
                  ),
                  ..._expenseCategories.map((c) => buildCategoryTile(c, false)),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 20, 20, 8),
                    child: Text('Income & Received Categories', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.green)),
                  ),
                  ...pureIncomeCategories.map((c) => buildCategoryTile(c, true)),
                  const SizedBox(height: 80),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryTab() {
    final q = _historySearchQuery.trim().toLowerCase();
    List<Txn> filteredTransactions = _allTransactions.where((tx) {
      final matchesMonth = tx['date'].month == _selectedMonth && tx['date'].year == _selectedYear;
      if (!matchesMonth) return false;
      if (q.isEmpty) return true;

      final merchant = '${tx['manualMerchant'] ?? tx['merchant'] ?? ''}'.toLowerCase();
      final category = '${tx['manualCategory'] ?? tx['category'] ?? ''}'.toLowerCase();
      final txnId = '${tx['manualTxnId'] ?? tx['txnId'] ?? ''}'.toLowerCase();
      return merchant.contains(q) || category.contains(q) || txnId.contains(q);
    }).toList();

    return SafeArea(
      child: Column(
        children: [
          _buildFilterHeader(onExport: () => _generateAndSavePDF(filteredTransactions), showExport: true),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
            child: TextField(
              controller: _historySearchController,
              onChanged: (val) => setState(() => _historySearchQuery = val),
              decoration: InputDecoration(
                hintText: 'Search merchant, category, or Txn ID...',
                prefixIcon: const Icon(Icons.search, size: 20, color: Colors.grey),
                suffixIcon: _historySearchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close, size: 18, color: Colors.grey),
                        onPressed: () {
                          _historySearchController.clear();
                          setState(() => _historySearchQuery = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: Colors.white,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: Colors.grey.shade200),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: Colors.grey.shade200),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Colors.deepPurpleAccent),
                ),
              ),
            ),
          ),
          Expanded(
            child: filteredTransactions.isEmpty
                ? Center(
                    child: Text(
                      q.isEmpty
                          ? 'No transactions for this month.'
                          : 'No transactions match "$_historySearchQuery".',
                      style: const TextStyle(color: Colors.grey),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 80),
                    itemCount: filteredTransactions.length,
                    itemBuilder: (context, index) {
                      final tx = filteredTransactions[index];
                      return TransactionCard(
                        tx: tx,
                        onEdit: _showEditTransactionDialog,
                        onPersist: _persistTransactionOverride,
                        refreshParent: setState,
                      );
                    },
                  ),
          )
        ],
      ),
    );
  }

  Widget _buildCopilotTab() {
    final activeMonth = _copilotMonth;
    _ensureYearAvailable(_overviewYear);
    List<Txn> filteredTxs = _allTransactions.where((tx) => tx['date'].month == activeMonth && tx['date'].year == _selectedYear).toList();

    bool isCoreExpense(Txn tx) {
      bool isInc = (tx['manualIsIncome'] ?? tx['isIncome']) == true;
      String cat = '${tx['manualCategory'] ?? tx['category']}';
      return !isInc && cat != 'Personal & Transfers';
    }

    double monthExpense = filteredTxs.where(isCoreExpense).fold(0.0, (sum, item) => sum + (item['amount'] as num).toDouble());

    int prevMonth = activeMonth == 1 ? 12 : activeMonth - 1;
    int prevYear = activeMonth == 1 ? _selectedYear - 1 : _selectedYear;
    double prevMonthExpense = _allTransactions
        .where((tx) => tx['date'].month == prevMonth && tx['date'].year == prevYear && isCoreExpense(tx))
        .fold(0.0, (sum, item) => sum + (item['amount'] as num).toDouble());
    double? momPercent = prevMonthExpense > 0 ? ((monthExpense - prevMonthExpense) / prevMonthExpense) * 100 : null;

    bool isCurrentMonth = activeMonth == DateTime.now().month && _selectedYear == DateTime.now().year;
    int daysToCalculate = isCurrentMonth ? DateTime.now().day : DateTime(_selectedYear, activeMonth + 1, 0).day;
    int totalDaysInMonth = DateTime(_selectedYear, activeMonth + 1, 0).day;
    int remainingDays = isCurrentMonth ? ((totalDaysInMonth - DateTime.now().day) + 1).clamp(1, 31) : 1;

    double dailyBurnRate = daysToCalculate > 0 ? monthExpense / daysToCalculate : 0.0;
    double targetTotal = isCurrentMonth ? (dailyBurnRate * totalDaysInMonth) : monthExpense;

    double remainingBudget = _monthlyBudget - monthExpense;
    double safeDailySpend = remainingBudget > 0 ? remainingBudget / remainingDays : 0.0;

    List<Txn> recurringTxs = filteredTxs.where((tx) => !((tx['manualIsIncome'] ?? tx['isIncome']) == true) && tx['isRecurring'] == true).toList();
    double recurringTotal = recurringTxs.fold(0.0, (sum, item) => sum + (item['amount'] as num).toDouble());
    final recurringLabels = recurringTxs.map((tx) {
      final source = _resolveSubscriptionSource(tx);
      final amt = (tx['amount'] as num).toDouble().toStringAsFixed(0);
      return '$source (₹$amt)';
    }).toList();

    final int overviewYr = _overviewYear;
    double autoYearExpense = _allTransactions
        .where((tx) => tx['date'].year == overviewYr && isCoreExpense(tx))
        .fold(0.0, (sum, item) => sum + (item['amount'] as num).toDouble());
    final yearAdj = _yearlyAdjustments[overviewYr];
    double effectiveYearExpense = autoYearExpense;
    String? yearAdjNote;
    if (yearAdj != null) {
      final adjVal = (yearAdj['value'] as num?)?.toDouble() ?? 0.0;
      if (yearAdj['mode'] == 'override') {
        effectiveYearExpense = adjVal;
        yearAdjNote = 'Manual override • Auto-tracked: ₹${autoYearExpense.toStringAsFixed(0)}';
      } else if (adjVal > 0) {
        effectiveYearExpense = autoYearExpense + adjVal;
        yearAdjNote = 'Includes +₹${adjVal.toStringAsFixed(0)} past spend';
      }
    }

    bool isCurrentOverviewYear = overviewYr == DateTime.now().year;
    int daysInOverviewYear = isCurrentOverviewYear
        ? DateTime.now().difference(DateTime(overviewYr, 1, 1)).inDays + 1
        : ((overviewYr % 4 == 0 && (overviewYr % 100 != 0 || overviewYr % 400 == 0)) ? 366 : 365);
    double yearlyDailyAvg = daysInOverviewYear > 0 ? effectiveYearExpense / daysInOverviewYear : 0.0;

    Map<String, double> catTotals = {};
    for (var tx in filteredTxs.where(isCoreExpense)) {
      String cat = '${tx['manualCategory'] ?? tx['category']}';
      catTotals[cat] = (catTotals[cat] ?? 0.0) + (tx['amount'] as num).toDouble();
    }
    String topCategory = "None yet";
    double topAmount = 0.0;
    catTotals.forEach((key, value) {
      if (value > topAmount) {
        topAmount = value;
        topCategory = key;
      }
    });

    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildFilterHeader(onExport: () {}, showExport: false),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Copilot Intelligence', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.grey.shade300),
                        ),
                        child: DropdownButton<int>(
                          value: activeMonth,
                          underline: const SizedBox(),
                          items: List.generate(12, (index) {
                            return DropdownMenuItem(
                              value: index + 1,
                              child: Text(DateFormat('MMM').format(DateTime(0, index + 1)), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                            );
                          }),
                          onChanged: (val) => setState(() => _copilotMonth = val!),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // 1. Active Forecast + Month-over-Month Delta
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 10, offset: Offset(0, 5))],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                Icon(isCurrentMonth ? Icons.auto_awesome : Icons.history_edu, color: Colors.amberAccent),
                                const SizedBox(width: 10),
                                Text(isCurrentMonth ? 'Active Forecast' : 'Historical Audit', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                              ],
                            ),
                            if (momPercent != null)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: momPercent <= 0 ? Colors.green.withOpacity(0.2) : Colors.red.withOpacity(0.2),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  '${momPercent <= 0 ? '↓' : '↑'} ${momPercent.abs().toStringAsFixed(0)}% vs last mo',
                                  style: TextStyle(
                                    color: momPercent <= 0 ? Colors.greenAccent : Colors.redAccent,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const Divider(color: Colors.white24, height: 28),
                        Text(isCurrentMonth ? 'Current Daily Burn Rate' : 'Average Daily Spend', style: const TextStyle(color: Colors.white54, fontSize: 12)),
                        Text('₹${dailyBurnRate.toStringAsFixed(0)} / day', style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 15),
                        Text(isCurrentMonth ? 'Projected Month-End Total' : 'Actual Month-End Total', style: const TextStyle(color: Colors.white54, fontSize: 12)),
                        Text('₹${targetTotal.toStringAsFixed(0)}', style: TextStyle(color: isCurrentMonth ? Colors.redAccent : Colors.greenAccent, fontSize: 28, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 2. Safe-to-Spend Daily Limit
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.grey.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.shield_outlined, color: Colors.teal, size: 20),
                                SizedBox(width: 10),
                                Text('Safe-to-Spend Limit', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                              ],
                            ),
                            TextButton(
                              onPressed: _showBudgetDialog,
                              style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(50, 26), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                              child: Text('Budget: ₹${_monthlyBudget.toStringAsFixed(0)} ✎', style: const TextStyle(fontSize: 12, color: Colors.deepPurpleAccent)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(isCurrentMonth ? 'Safe Daily Spend' : 'Budget Status', style: const TextStyle(color: Colors.grey, fontSize: 12)),
                                Text(
                                  remainingBudget >= 0
                                      ? (isCurrentMonth ? '₹${safeDailySpend.toStringAsFixed(0)} / day' : 'Under Budget')
                                      : 'Over by ₹${remainingBudget.abs().toStringAsFixed(0)}',
                                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: remainingBudget >= 0 ? Colors.teal : Colors.redAccent),
                                ),
                              ],
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                const Text('Remaining', style: TextStyle(color: Colors.grey, fontSize: 12)),
                                Text(
                                  '₹${(remainingBudget > 0 ? remainingBudget : 0).toStringAsFixed(0)}',
                                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.black87),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        LinearProgressIndicator(
                          value: (_monthlyBudget > 0 ? (monthExpense / _monthlyBudget) : 0.0).clamp(0.0, 1.0).toDouble(),
                          backgroundColor: Colors.grey.shade200,
                          color: remainingBudget >= 0 ? Colors.teal : Colors.redAccent,
                          minHeight: 8,
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 3. Detected Subscriptions / Recurring
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.grey.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.autorenew, color: Colors.blueAccent, size: 22),
                                const SizedBox(width: 12),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Detected Subscriptions', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                                    Text(
                                      recurringTxs.isEmpty ? 'No recurring charges' : '${recurringTxs.length} AutoPay / renewal${recurringTxs.length == 1 ? '' : 's'}',
                                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            Text('₹${recurringTotal.toStringAsFixed(0)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.blueAccent)),
                          ],
                        ),
                        if (recurringLabels.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: recurringLabels.map((label) => Chip(
                              label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.blueAccent)),
                              backgroundColor: Colors.blue.shade50,
                              side: BorderSide.none,
                              visualDensity: VisualDensity.compact,
                            )).toList(),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 4. Yearly Overview (Per-Year Switchable & Editable)
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.grey.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.calendar_today, color: Colors.indigoAccent, size: 18),
                                SizedBox(width: 8),
                                Text('Yearly Overview', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                              ],
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  decoration: BoxDecoration(
                                    color: Colors.indigo.shade50,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: DropdownButton<int>(
                                    value: overviewYr,
                                    isDense: true,
                                    underline: const SizedBox(),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.indigoAccent,
                                    ),
                                    items: _availableYears
                                        .map((yr) => DropdownMenuItem(value: yr, child: Text('$yr')))
                                        .toList(),
                                    onChanged: (val) => setState(() => _overviewYear = val!),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                TextButton(
                                  onPressed: () => _showYearlyOverviewEditDialog(overviewYr, autoYearExpense),
                                  style: TextButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    minimumSize: const Size(44, 26),
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: const Text(
                                    'Edit ✎',
                                    style: TextStyle(fontSize: 12, color: Colors.deepPurpleAccent, fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Yearly Avg Daily Spend', style: TextStyle(color: Colors.grey, fontSize: 12)),
                                Text('₹${yearlyDailyAvg.toStringAsFixed(0)} / day', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.indigoAccent)),
                              ],
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text('Total $overviewYr Spend', style: const TextStyle(color: Colors.grey, fontSize: 12)),
                                Text('₹${effectiveYearExpense.toStringAsFixed(0)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.black87)),
                              ],
                            ),
                          ],
                        ),
                        if (yearAdjNote != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            yearAdjNote,
                            style: TextStyle(fontSize: 11, color: Colors.indigo.shade400, fontWeight: FontWeight.w500),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 5. Spending Anomaly
                  if (topAmount > 0) Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.grey.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.analytics, color: Colors.deepPurpleAccent),
                            SizedBox(width: 10),
                            Text('Spending Anomaly', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                          ],
                        ),
                        const SizedBox(height: 15),
                        Text('Your highest core expense category was $topCategory at ₹${topAmount.toStringAsFixed(0)}.', style: const TextStyle(fontSize: 14, color: Colors.black87)),
                        const SizedBox(height: 10),
                        LinearProgressIndicator(
                          value: monthExpense > 0 ? (topAmount / monthExpense).clamp(0.0, 1.0).toDouble() : 0.0,
                          backgroundColor: Colors.grey.shade200,
                          color: Colors.deepPurpleAccent,
                          minHeight: 8,
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 80),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    List<Widget> pages = [
      _buildDashboard(),
      _buildCategoriesTab(),
      _buildHistoryTab(),
      _buildCopilotTab(),
    ];

    return Scaffold(
      backgroundColor: const Color(0xFFF3F4F6),
      body: pages[_currentIndex],
      floatingActionButton: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FloatingActionButton.extended(
            heroTag: 'my_qr_fab',
            backgroundColor: Colors.white,
            foregroundColor: Colors.deepPurpleAccent,
            elevation: 3,
            icon: const Icon(Icons.qr_code_2),
            label: const Text('My QR', style: TextStyle(fontWeight: FontWeight.bold)),
            onPressed: _showMyQrSheet,
          ),
          const SizedBox(width: 10),
          FloatingActionButton.extended(
            heroTag: 'scan_pay_fab',
            backgroundColor: Colors.deepPurpleAccent,
            foregroundColor: Colors.white,
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('Scan & Pay', style: TextStyle(fontWeight: FontWeight.bold)),
            onPressed: _openScanAndPay,
          ),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        type: BottomNavigationBarType.fixed,
        currentIndex: _currentIndex,
        selectedItemColor: Colors.deepPurpleAccent,
        unselectedItemColor: Colors.grey,
        onTap: (index) => setState(() => _currentIndex = index),
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.dashboard), label: 'Dashboard'),
          BottomNavigationBarItem(icon: Icon(Icons.category), label: 'Categories'),
          BottomNavigationBarItem(icon: Icon(Icons.history), label: 'History'),
          BottomNavigationBarItem(icon: Icon(Icons.auto_awesome), label: 'Copilot'),
        ],
      ),
    );
  }
}

class TransactionCard extends StatefulWidget {
  final Txn tx;
  final Function onEdit;
  final Future<void> Function(Txn) onPersist;
  final Function refreshParent;

  const TransactionCard({
    super.key,
    required this.tx,
    required this.onEdit,
    required this.onPersist,
    required this.refreshParent,
  });

  @override
  State<TransactionCard> createState() => _TransactionCardState();
}

class _TransactionCardState extends State<TransactionCard> {
  @override
  Widget build(BuildContext context) {
    final isIncome = (widget.tx['manualIsIncome'] ?? widget.tx['isIncome']) == true;
    final isRecurring = widget.tx['isRecurring'] == true;
    final isFraud = widget.tx['isFraud'] == true;
    final category = '${widget.tx['manualCategory'] ?? widget.tx['category'] ?? 'General'}';
    final source = '${widget.tx['source'] ?? 'SMS'}';
    final dt = widget.tx['date'] is DateTime ? widget.tx['date'] as DateTime : DateTime.now();
    final dateStr = DateFormat('dd MMM, hh:mm a').format(dt);
    final displayTxnId = '${widget.tx['manualTxnId'] ?? widget.tx['txnId'] ?? 'N/A'}';
    final displayMerchant = '${widget.tx['manualMerchant'] ?? widget.tx['merchant'] ?? 'Transaction'}';
    final amountVal = (widget.tx['amount'] as num?)?.toDouble() ?? 0.0;

    return Card(
      color: isFraud ? Colors.red.shade50 : Colors.white,
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
      child: ExpansionTile(
        shape: const Border(),
        leading: CircleAvatar(
          backgroundColor: isFraud ? Colors.red.shade100 : (isIncome ? Colors.green.shade50 : Colors.purple.shade50),
          child: Icon(isFraud ? Icons.warning : (isIncome ? Icons.download : Icons.upload), color: isFraud ? Colors.red : (isIncome ? Colors.green : Colors.purple)),
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                displayMerchant,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.bold, color: isFraud ? Colors.red : Colors.black87),
              ),
            ),
            if (isRecurring && !isFraud) const Padding(padding: EdgeInsets.only(left: 8.0), child: Icon(Icons.autorenew, size: 16, color: Colors.blueAccent)),
          ],
        ),
        subtitle: Text('$category • $source', style: TextStyle(color: isFraud ? Colors.red.shade300 : Colors.grey.shade600, fontSize: 12)),
        trailing: Text(
          '${isIncome ? '+' : '-'} ₹${amountVal.toStringAsFixed(0)}',
          style: TextStyle(color: isFraud ? Colors.red : (isIncome ? Colors.green : Colors.black87), fontWeight: FontWeight.bold, fontSize: 16),
        ),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            width: double.infinity,
            color: isFraud ? Colors.red.shade50 : Colors.grey.shade50,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Date: $dateStr', style: const TextStyle(fontSize: 12, color: Colors.black54)),
                    if (displayTxnId != 'N/A' && displayTxnId != 'UPI_DIRECT')
                      Text('Txn ID: $displayTxnId', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isFraud ? Colors.redAccent : Colors.blueAccent)),
                  ],
                ),
                const SizedBox(height: 8),
                Text('Raw Alert ($source):', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isFraud ? Colors.red.shade700 : Colors.grey.shade700)),
                Text('${widget.tx['body'] ?? ''}', style: TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: isFraud ? Colors.red.shade900 : Colors.black87)),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton.icon(
                      onPressed: () {
                        widget.refreshParent(() {
                          widget.tx['isFraud'] = !isFraud;
                        });
                        widget.onPersist(widget.tx);
                      },
                      icon: Icon(isFraud ? Icons.check_circle : Icons.warning_amber_rounded, color: isFraud ? Colors.green : Colors.red, size: 18),
                      label: Text(isFraud ? 'Mark as Safe' : 'Flag Fraud', style: TextStyle(color: isFraud ? Colors.green : Colors.red)),
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: () => widget.onEdit(widget.tx, widget.refreshParent),
                      icon: const Icon(Icons.edit, color: Colors.deepPurpleAccent, size: 18),
                      label: const Text('Edit Txn', style: TextStyle(color: Colors.deepPurpleAccent)),
                    ),
                  ],
                )
              ],
            ),
          )
        ],
      ),
    );
  }
}

class CategoryDetailScreen extends StatefulWidget {
  final String categoryName;
  final double categoryTotal;
  final List<Txn> transactions;
  final IconData icon;
  final bool isIncome;
  final int month;
  final int year;
  final Function onEditTxn;
  final Future<void> Function(Txn) onPersistTxn;

  const CategoryDetailScreen({
    super.key,
    required this.categoryName,
    required this.categoryTotal,
    required this.transactions,
    required this.icon,
    required this.isIncome,
    required this.month,
    required this.year,
    required this.onEditTxn,
    required this.onPersistTxn,
  });

  @override
  State<CategoryDetailScreen> createState() => _CategoryDetailScreenState();
}

class _CategoryDetailScreenState extends State<CategoryDetailScreen> {
  @override
  Widget build(BuildContext context) {
    final monthName = DateFormat('MMMM').format(DateTime(0, widget.month));
    final matchingTxs = widget.transactions
        .where((tx) => '${tx['manualCategory'] ?? tx['category']}' == widget.categoryName)
        .toList();
    final liveTotal = matchingTxs.fold(0.0, (sum, tx) => sum + ((tx['amount'] as num?)?.toDouble() ?? 0.0));

    return Scaffold(
      backgroundColor: const Color(0xFFF3F4F6),
      appBar: AppBar(
        title: Text(widget.categoryName, style: const TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: Colors.white,
        foregroundColor: Colors.black87,
        elevation: 0,
      ),
      body: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.all(24),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    CircleAvatar(backgroundColor: widget.isIncome ? Colors.green.shade50 : Colors.purple.shade50, child: Icon(widget.icon, color: widget.isIncome ? Colors.green : Colors.purpleAccent)),
                    const SizedBox(width: 15),
                    Text('$monthName Total', style: const TextStyle(fontSize: 16, color: Colors.grey, fontWeight: FontWeight.bold)),
                  ],
                ),
                Text('${widget.isIncome ? '+' : ''}₹${liveTotal.toStringAsFixed(0)}', style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: widget.isIncome ? Colors.green : Colors.black87)),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: matchingTxs.isEmpty
                ? const Center(child: Text('No transactions found.'))
                : ListView.builder(
                    physics: const BouncingScrollPhysics(),
                    itemCount: matchingTxs.length,
                    itemBuilder: (context, index) {
                      return TransactionCard(
                        tx: matchingTxs[index],
                        onEdit: widget.onEditTxn,
                        onPersist: widget.onPersistTxn,
                        refreshParent: setState,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  bool _hasScanned = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan UPI QR Code'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: MobileScanner(
        onDetect: (BarcodeCapture capture) {
          if (_hasScanned || !mounted) return;
          for (final barcode in capture.barcodes) {
            final raw = barcode.rawValue;
            if (raw != null && raw.isNotEmpty) {
              _hasScanned = true;
              Navigator.pop(context, raw);
              break;
            }
          }
        },
      ),
    );
  }
}