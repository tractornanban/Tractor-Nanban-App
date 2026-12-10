import 'dart:io';
import 'package:flutter/foundation.dart';
import '../core/constants/app_constants.dart';
import '../core/l10n/app_strings.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';
import '../core/utils/id_generator.dart';
import '../models/implement_model.dart';
import '../models/invoice_item_model.dart';
import '../models/invoice_model.dart';
import '../models/notification_model.dart';
import '../models/party_model.dart';
import '../models/payment_model.dart';
import '../models/work_model.dart';
import '../services/backup_service.dart';
import '../services/crash_recovery_service.dart';
import '../services/database_service.dart';
import '../services/restore_service.dart';
import '../services/settings_service.dart';

enum ChartFilter { day, week, month }

class ChartBucket {
  final String label;
  final double runHours;
  final double amountRupees;

  const ChartBucket({
    required this.label,
    required this.runHours,
    required this.amountRupees,
  });
}

class AppProvider extends ChangeNotifier {
  final DatabaseService db;
  final SettingsService settings;
  late final BackupService backupService;
  late final RestoreService restoreService;
  late final CrashRecoveryService crashRecovery;

  AppProvider({
    required this.db,
    required this.settings,
    String? customRecoveryDirPath,
  }) {
    backupService = BackupService(databaseService: db, settingsService: settings);
    restoreService = RestoreService(
      databaseService: db,
      settingsService: settings,
      backupService: backupService,
    );
    crashRecovery = CrashRecoveryService(
      databaseService: db,
      customRecoveryDirPath: customRecoveryDirPath,
    );
  }

  bool _isLoading = false;
  bool get isLoading => _isLoading;

  // Navigation tab index
  int _currentTabIndex = 0;
  int get currentTabIndex => _currentTabIndex;
  void setTabIndex(int index) {
    if (_currentTabIndex != index) {
      _currentTabIndex = index;
      notifyListeners();
    }
  }

  // Core data lists
  List<ImplementModel> _implements = [];
  List<PartyModel> _parties = [];
  List<WorkModel> _workEntries = [];
  List<InvoiceModel> _invoices = [];
  List<PaymentModel> _payments = [];
  List<NotificationModel> _notifications = [];

  // Precomputed O(1) lookup caches rebuilt once per refreshAll()
  Map<String, List<WorkModel>> _worksByParty = {};
  Map<String, List<InvoiceModel>> _invoicesByParty = {};
  Map<String, int> _paidByInvoicePaise = {};
  final Map<ChartFilter, List<ChartBucket>> _chartCache = {};
  int _unreadNotificationsCount = 0;

  List<ImplementModel> get implementsList => _implements;
  List<PartyModel> get parties => _parties;
  List<WorkModel> get workEntries => _workEntries;
  List<InvoiceModel> get invoices => _invoices;
  List<PaymentModel> get payments => _payments;
  List<NotificationModel> get notifications => _notifications;
  int get unreadNotificationsCount => _unreadNotificationsCount;

  // Dashboard metrics
  int _totalAmountEarnedPaise = 0;
  int _totalInvoicedPaise = 0;
  int _totalUnbilledWorkPaise = 0;
  int _totalRunTimeMinutes = 0;
  ChartFilter _chartFilter = ChartFilter.week;

  int get totalAmountEarnedPaise => _totalAmountEarnedPaise;
  int get totalInvoicedPaise => _totalInvoicedPaise;
  int get totalUnbilledWorkPaise => _totalUnbilledWorkPaise;
  int get pendingAmountPaise =>
      (_totalInvoicedPaise + _totalUnbilledWorkPaise - _totalAmountEarnedPaise).clamp(0, 1 << 60);
  int get totalRunTimeMinutes => _totalRunTimeMinutes;
  ChartFilter get chartFilter => _chartFilter;

  // Settings
  bool _use24Hour = false;
  String _dateFormat = 'dd/MM/yyyy';
  String? _lastBackupDate;
  String? _lastBackupFile;
  String _upiId = '';
  String _upiPayeeName = AppConstants.appName;
  String _languageCode = 'en';
  String _profileName = '';
  String _profileCompanyName = '';
  String _profileImagePath = '';
  bool _hasProfileImageFile = false;
  bool _showProfileNameInPdf = false;
  bool _showProfileCompanyInPdf = false;
  bool _showProfilePhotoInPdf = false;
  AppThemePreset _themePreset = AppThemePreset.classicGreen;

  bool get use24Hour => _use24Hour;
  String get dateFormat => _dateFormat;
  String? get lastBackupDate => _lastBackupDate;
  String? get lastBackupFile => _lastBackupFile;
  String get upiId => _upiId;
  String get upiPayeeName => _upiPayeeName;
  String get upiRedirectUrl => AppConstants.defaultUpiRedirectUrl;
  String get languageCode => _languageCode;
  String get profileName => _profileName;
  String get profileCompanyName => _profileCompanyName;
  String get profileImagePath => _profileImagePath;
  bool get hasProfileImageFile => _hasProfileImageFile;
  bool get showProfileNameInPdf => _showProfileNameInPdf;
  bool get showProfileCompanyInPdf => _showProfileCompanyInPdf;
  bool get showProfilePhotoInPdf => _showProfilePhotoInPdf;
  AppThemePreset get themePreset => _themePreset;
  AppStrings get strings => AppStrings(_languageCode);

  Future<void> initialize() async {
    _isLoading = true;
    notifyListeners();
    try {
      final recovered = await crashRecovery.verifyAndRecoverIfNeeded();
      if (recovered) {
        await addNotification(
          title: 'Auto-Recovered Data',
          message: 'Database was restored automatically from internal fail-safe backup.',
          category: 'backup',
        );
      }
      await _loadSettings();
      await refreshAll(scheduleRecoverySnapshot: false);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> _loadSettings() async {
    final results = await Future.wait<dynamic>([
      settings.getUse24Hour(),
      settings.getDateFormat(),
      settings.getLastBackupDate(),
      settings.getLastBackupFile(),
      settings.getUpiId(),
      settings.getUpiPayeeName(),
      settings.getUpiRedirectUrl(),
      settings.getLanguageCode(),
      settings.getProfileName(),
      settings.getProfileCompanyName(),
      settings.getProfileImagePath(),
      settings.getShowProfileNameInPdf(),
      settings.getShowProfileCompanyInPdf(),
      settings.getShowProfilePhotoInPdf(),
      settings.getThemePreset(),
    ]);

    _use24Hour = results[0] as bool;
    _dateFormat = results[1] as String;
    _lastBackupDate = results[2] as String?;
    _lastBackupFile = results[3] as String?;
    _upiId = (results[4] as String?) ?? '';
    _upiPayeeName = results[5] as String;
    _languageCode = results[7] as String;
    _profileName = results[8] as String;
    _profileCompanyName = results[9] as String;
    _profileImagePath = results[10] as String;
    _showProfileNameInPdf = results[11] as bool;
    _showProfileCompanyInPdf = results[12] as bool;
    _showProfilePhotoInPdf = results[13] as bool;
    _themePreset = AppThemePreset.fromId(results[14] as String);

    _hasProfileImageFile =
        _profileImagePath.isNotEmpty && await File(_profileImagePath).exists();
  }

  Future<void> refreshAll({bool scheduleRecoverySnapshot = true}) async {
    // Load all 6 tables in parallel and compute dashboard totals & O(1) maps in memory.
    final results = await Future.wait<dynamic>([
      db.getImplements(activeOnly: true),
      db.getParties(includeArchived: false),
      db.getWorkEntries(),
      db.getInvoices(),
      db.getPayments(),
      db.getNotifications(),
    ]);

    _implements = results[0] as List<ImplementModel>;
    _parties = results[1] as List<PartyModel>;
    _workEntries = results[2] as List<WorkModel>;
    _invoices = results[3] as List<InvoiceModel>;
    _payments = results[4] as List<PaymentModel>;
    _notifications = results[5] as List<NotificationModel>;

    final worksByParty = <String, List<WorkModel>>{};
    int unbilledWorkPaise = 0;
    int runTimeMinutes = 0;
    for (final w in _workEntries) {
      worksByParty.putIfAbsent(w.partyId, () => []).add(w);
      if (!w.isBilled) {
        unbilledWorkPaise += w.totalAmountPaise;
      }
      if (w.isImplement) {
        runTimeMinutes += w.durationMinutes ?? 0;
      }
    }
    _worksByParty = worksByParty;
    _totalUnbilledWorkPaise = unbilledWorkPaise;
    _totalRunTimeMinutes = runTimeMinutes;

    final invoicesByParty = <String, List<InvoiceModel>>{};
    int invoicedPaise = 0;
    for (final inv in _invoices) {
      invoicesByParty.putIfAbsent(inv.partyId, () => []).add(inv);
      invoicedPaise += inv.totalAmountPaise;
    }
    _invoicesByParty = invoicesByParty;
    _totalInvoicedPaise = invoicedPaise;

    final paidByInvoice = <String, int>{};
    int earnedPaise = 0;
    for (final p in _payments) {
      paidByInvoice[p.invoiceId] = (paidByInvoice[p.invoiceId] ?? 0) + p.amountPaise;
      earnedPaise += p.amountPaise;
    }
    _paidByInvoicePaise = paidByInvoice;
    _totalAmountEarnedPaise = earnedPaise;

    _unreadNotificationsCount = _notifications.where((n) => !n.isRead).length;
    _chartCache.clear();

    if (scheduleRecoverySnapshot) {
      crashRecovery.scheduleSnapshot();
    }

    notifyListeners();
  }

  void setChartFilter(ChartFilter filter) {
    if (_chartFilter != filter) {
      _chartFilter = filter;
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------
  // CHART SERIES COMPUTATION FROM DATABASE RECORDS
  // ---------------------------------------------------------------------------

  List<ChartBucket> getChartBuckets([DateTime? referenceNow]) {
    if (referenceNow == null && _chartCache.containsKey(_chartFilter)) {
      return _chartCache[_chartFilter]!;
    }
    final now = referenceNow ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    late final List<ChartBucket> result;
    if (_chartFilter == ChartFilter.day) {
      // Last 7 days labeled by DD/MM
      result = List.generate(7, (i) {
        final day = today.subtract(Duration(days: 6 - i));
        return _computeBucketForDateRange(
          label: '${day.day.toString().padLeft(2, '0')}/${day.month.toString().padLeft(2, '0')}',
          start: day,
          end: day,
        );
      });
    } else if (_chartFilter == ChartFilter.week) {
      // Current week Mon -> Sun
      final monday = today.subtract(Duration(days: today.weekday - 1));
      const dayLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      result = List.generate(7, (i) {
        final day = monday.add(Duration(days: i));
        return _computeBucketForDateRange(
          label: dayLabels[i],
          start: day,
          end: day,
        );
      });
    } else {
      // Last 6 months labeled by MMM
      const monthNames = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      result = List.generate(6, (i) {
        final target = DateTime(now.year, now.month - (5 - i), 1);
        final start = DateTime(target.year, target.month, 1);
        final end = DateTime(target.year, target.month + 1, 0);
        return _computeBucketForDateRange(
          label: monthNames[target.month - 1],
          start: start,
          end: end,
        );
      });
    }

    if (referenceNow == null) {
      _chartCache[_chartFilter] = result;
    }
    return result;
  }

  ChartBucket _computeBucketForDateRange({
    required String label,
    required DateTime start,
    required DateTime end,
  }) {
    int totalMinutes = 0;
    int totalPaise = 0;

    for (final w in _workEntries) {
      final parsed = DateTime.tryParse(w.workDate);
      if (parsed == null) continue;
      final d = DateTime(parsed.year, parsed.month, parsed.day);
      if (!d.isBefore(start) && !d.isAfter(end)) {
        if (w.isImplement) {
          totalMinutes += (w.durationMinutes ?? 0);
        }
        totalPaise += w.totalAmountPaise;
      }
    }

    return ChartBucket(
      label: label,
      runHours: totalMinutes / 60.0,
      amountRupees: totalPaise / 100.0,
    );
  }

  // ---------------------------------------------------------------------------
  // IMPLEMENTS
  // ---------------------------------------------------------------------------

  Future<void> addImplement({required String name, required int hourlyRatePaise}) async {
    final nowIso = DateTime.now().toIso8601String();
    final implement = ImplementModel(
      id: IdGenerator.nextId(),
      name: name.trim(),
      hourlyRatePaise: hourlyRatePaise,
      isActive: true,
      createdAt: nowIso,
      updatedAt: nowIso,
    );
    await db.insertImplement(implement);
    await refreshAll();
  }

  Future<void> updateImplement(ImplementModel implement, {required String name, required int hourlyRatePaise}) async {
    final updated = implement.copyWith(
      name: name.trim(),
      hourlyRatePaise: hourlyRatePaise,
      updatedAt: DateTime.now().toIso8601String(),
    );
    await db.updateImplement(updated);
    await refreshAll();
  }

  Future<void> deleteImplement(String id) async {
    await db.deactivateImplement(id);
    await refreshAll();
  }

  // ---------------------------------------------------------------------------
  // PARTIES
  // ---------------------------------------------------------------------------

  Future<void> addParty({required String name, String reference = '', String? phone, String? notes}) async {
    final nowIso = DateTime.now().toIso8601String();
    final party = PartyModel(
      id: IdGenerator.nextId(),
      name: name.trim(),
      reference: reference.trim(),
      phone: phone?.trim(),
      notes: notes?.trim(),
      isArchived: false,
      createdAt: nowIso,
      updatedAt: nowIso,
    );
    await db.insertParty(party);
    await refreshAll();
  }

  Future<void> updateParty(PartyModel party, {required String name, String reference = ''}) async {
    final updated = party.copyWith(
      name: name.trim(),
      reference: reference.trim(),
      updatedAt: DateTime.now().toIso8601String(),
    );
    await db.updateParty(updated);
    await refreshAll();
  }

  Future<void> deleteOrArchiveParty(String partyId) async {
    await db.archiveOrDeleteParty(partyId);
    await refreshAll();
  }

  // ---------------------------------------------------------------------------
  // WORK ENTRIES
  // ---------------------------------------------------------------------------

  List<WorkModel> worksForParty(String partyId) {
    return _worksByParty[partyId] ?? const [];
  }

  List<WorkModel> unbilledWorksForParty(String partyId) {
    return (_worksByParty[partyId] ?? const []).where((w) => !w.isBilled).toList();
  }

  List<WorkModel> billedWorksForParty(String partyId) {
    return (_worksByParty[partyId] ?? const []).where((w) => w.isBilled).toList();
  }

  Future<void> addImplementWork({
    required String partyId,
    required ImplementModel implement,
    required int durationMinutes,
    required DateTime workDate,
  }) async {
    final totalPaise = ((durationMinutes / 60.0) * implement.hourlyRatePaise).round();
    final nowIso = DateTime.now().toIso8601String();
    final work = WorkModel(
      id: IdGenerator.nextId(),
      partyId: partyId,
      workType: AppConstants.workTypeImplement,
      implementId: implement.id,
      implementNameSnapshot: implement.name,
      durationMinutes: durationMinutes,
      rateSnapshotPaise: implement.hourlyRatePaise,
      totalAmountPaise: totalPaise,
      workDate: _toIsoDateOnly(workDate),
      createdAt: nowIso,
      updatedAt: nowIso,
    );
    await db.insertWorkEntry(work);
    await refreshAll();
  }

  Future<void> addTrailerWork({
    required String partyId,
    required String purpose,
    required int tripCount,
    required int pricePerTripPaise,
    required DateTime workDate,
  }) async {
    final totalPaise = tripCount * pricePerTripPaise;
    final nowIso = DateTime.now().toIso8601String();
    final work = WorkModel(
      id: IdGenerator.nextId(),
      partyId: partyId,
      workType: AppConstants.workTypeTrailer,
      implementNameSnapshot: purpose.trim().isEmpty ? 'Trailer' : purpose.trim(),
      purpose: purpose.trim(),
      tripCount: tripCount,
      rateSnapshotPaise: pricePerTripPaise,
      totalAmountPaise: totalPaise,
      workDate: _toIsoDateOnly(workDate),
      createdAt: nowIso,
      updatedAt: nowIso,
    );
    await db.insertWorkEntry(work);
    await refreshAll();
  }

  Future<void> updateWorkEntry(WorkModel updated) async {
    await db.updateWorkEntry(updated.copyWith(updatedAt: DateTime.now().toIso8601String()));
    await refreshAll();
  }

  Future<void> deleteWorkEntry(String workId) async {
    await db.deleteWorkEntry(workId);
    await refreshAll();
  }

  // ---------------------------------------------------------------------------
  // INVOICES
  // ---------------------------------------------------------------------------

  Future<InvoiceModel> generateInvoice({
    required PartyModel party,
    required List<WorkModel> selectedWorks,
    int discountAmountPaise = 0,
  }) async {
    final invoice = await db.generateInvoice(
      party: party,
      selectedWorks: selectedWorks,
      discountAmountPaise: discountAmountPaise,
    );
    await addNotification(
      title: 'Invoice Generated',
      message:
          '${invoice.invoiceNumber} created for ${party.name} (${Formatters.formatPaise(invoice.totalAmountPaise)}).',
      category: 'invoice',
    );
    await refreshAll();
    return invoice;
  }

  Future<List<InvoiceItemModel>> getInvoiceItems(String invoiceId) => db.getInvoiceItems(invoiceId);

  int getPaidAmountForInvoiceSync(String invoiceId) {
    return _paidByInvoicePaise[invoiceId] ?? 0;
  }

  int getRemainingBalanceForInvoiceSync(InvoiceModel invoice) {
    final paid = getPaidAmountForInvoiceSync(invoice.id);
    return (invoice.totalAmountPaise - paid).clamp(0, invoice.totalAmountPaise);
  }

  List<InvoiceModel> invoicesForParty(String partyId) {
    return _invoicesByParty[partyId] ?? const [];
  }

  // ---------------------------------------------------------------------------
  // PAYMENTS & TALLY
  // ---------------------------------------------------------------------------

  Future<void> recordPayment({
    required InvoiceModel invoice,
    required int amountPaise,
    required String paymentMethod,
    required DateTime paymentDate,
    String? notes,
  }) async {
    final payment = PaymentModel(
      id: IdGenerator.nextId(),
      invoiceId: invoice.id,
      partyId: invoice.partyId,
      amountPaise: amountPaise,
      paymentMethod: paymentMethod,
      paymentDate: paymentDate.toIso8601String(),
      notes: notes,
      createdAt: DateTime.now().toIso8601String(),
    );
    await db.recordPayment(payment);
    await addNotification(
      title: 'Payment Recorded',
      message:
          'Received ${Formatters.formatPaise(amountPaise)} via $paymentMethod for ${invoice.invoiceNumber}.',
      category: 'payment',
    );
    await refreshAll();
  }

  Future<int> recordTallyPayment({
    required PartyModel party,
    required List<WorkModel> selectedWorks,
    required String paymentMethod,
    required DateTime paymentDate,
    required String tallyBatchId,
  }) async {
    final recordedPaise = await db.recordTallyPayments(
      partyId: party.id,
      selectedBilledWorks: selectedWorks,
      paymentMethod: paymentMethod,
      paymentDate: paymentDate,
      tallyBatchId: tallyBatchId,
    );
    if (recordedPaise > 0) {
      await addNotification(
        title: 'Tally Payment Recorded',
        message:
            'Recorded ${Formatters.formatPaise(recordedPaise)} via $paymentMethod for ${party.name}.',
        category: 'payment',
      );
      await refreshAll();
    }
    return recordedPaise;
  }

  Future<void> untallyInvoice({required InvoiceModel invoice}) async {
    final deleted = await db.deletePaymentsForInvoice(invoice.id);
    if (deleted > 0) {
      await addNotification(
        title: 'Invoice Untallied',
        message:
            'Untallied ${invoice.invoiceNumber} for ${invoice.partyNameSnapshot}.',
        category: 'payment',
      );
      await refreshAll();
    }
  }

  // ---------------------------------------------------------------------------
  // NOTIFICATIONS & SETTINGS & BACKUP META
  // ---------------------------------------------------------------------------

  Future<void> addNotification({
    required String title,
    required String message,
    required String category,
  }) async {
    final notification = NotificationModel(
      id: IdGenerator.nextId(),
      title: title,
      message: message,
      category: category,
      createdAt: DateTime.now().toIso8601String(),
    );
    await db.insertNotification(notification);
  }

  Future<void> markAllNotificationsRead() async {
    await db.markAllNotificationsRead();
    await refreshAll();
  }

  Future<void> clearNotifications() async {
    await db.clearNotifications();
    await refreshAll();
  }

  Future<void> setUse24Hour(bool value) async {
    await settings.setUse24Hour(value);
    _use24Hour = value;
    notifyListeners();
  }

  Future<void> setDateFormat(String format) async {
    await settings.setDateFormat(format);
    _dateFormat = format;
    notifyListeners();
  }

  Future<void> setUpiSettings({
    required String upiId,
    required String payeeName,
    String? redirectUrl,
  }) async {
    final cleanUpi = upiId.trim();
    final cleanName = payeeName.trim().isEmpty ? AppConstants.appName : payeeName.trim();
    await settings.setUpiId(cleanUpi);
    await settings.setUpiPayeeName(cleanName);
    _upiId = cleanUpi;
    _upiPayeeName = cleanName;
    notifyListeners();
  }

  Future<void> setLanguageCode(String code) async {
    final normalized = (code == 'ta') ? 'ta' : 'en';
    await settings.setLanguageCode(normalized);
    _languageCode = normalized;
    notifyListeners();
  }

  Future<void> setProfileDetails({
    required String name,
    required String companyName,
    String? imagePath,
  }) async {
    final cleanName = name.trim();
    final cleanCompany = companyName.trim();
    final cleanImg = imagePath ?? _profileImagePath;
    await settings.setProfileName(cleanName);
    await settings.setProfileCompanyName(cleanCompany);
    await settings.setProfileImagePath(cleanImg);
    _profileName = cleanName;
    _profileCompanyName = cleanCompany;
    _profileImagePath = cleanImg;
    _hasProfileImageFile = cleanImg.isNotEmpty && await File(cleanImg).exists();
    notifyListeners();
  }

  Future<void> setShowProfileNameInPdf(bool value) async {
    await settings.setShowProfileNameInPdf(value);
    _showProfileNameInPdf = value;
    notifyListeners();
  }

  Future<void> setShowProfileCompanyInPdf(bool value) async {
    await settings.setShowProfileCompanyInPdf(value);
    _showProfileCompanyInPdf = value;
    notifyListeners();
  }

  Future<void> setShowProfilePhotoInPdf(bool value) async {
    await settings.setShowProfilePhotoInPdf(value);
    _showProfilePhotoInPdf = value;
    notifyListeners();
  }

  Future<void> setThemePreset(AppThemePreset preset) async {
    await settings.setThemePreset(preset.id);
    _themePreset = preset;
    notifyListeners();
  }

  Future<void> updateLastBackupInfo(String isoDate, String fileName) async {
    await settings.setLastBackupInfo(isoDate, fileName);
    _lastBackupDate = isoDate;
    _lastBackupFile = fileName;
    await addNotification(
      title: 'Backup Completed',
      message: 'Exported backup file: $fileName',
      category: 'backup',
    );
    await refreshAll();
  }

  Future<void> clearAllAppData() async {
    await db.clearAllData();
    await crashRecovery.clearSnapshots();
    await refreshAll(scheduleRecoverySnapshot: false);
  }

  String _toIsoDateOnly(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}

