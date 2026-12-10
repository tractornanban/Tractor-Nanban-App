import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../core/constants/app_constants.dart';
import '../core/utils/id_generator.dart';
import '../models/implement_model.dart';
import '../models/invoice_item_model.dart';
import '../models/invoice_model.dart';
import '../models/notification_model.dart';
import '../models/party_model.dart';
import '../models/payment_model.dart';
import '../models/work_model.dart';

class DatabaseService {
  Database? _db;
  final String? customDbPath;
  final DatabaseFactory? customFactory;

  DatabaseService({this.customDbPath, this.customFactory});

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    _db = await _initDatabase();
    return _db!;
  }

  Future<Database> _initDatabase() async {
    final factory = customFactory ?? databaseFactory;
    final dbPath = customDbPath ?? p.join(await getDatabasesPath(), AppConstants.databaseName);

    return factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: AppConstants.databaseVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
          if (customDbPath != inMemoryDatabasePath) {
            await db.rawQuery('PRAGMA journal_mode = WAL');
            await db.execute('PRAGMA synchronous = NORMAL');
          }
        },
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
  }

  Future<bool> checkIntegrity() async {
    try {
      final db = await database;
      final res = await db.rawQuery('PRAGMA quick_check');
      if (res.isEmpty) return false;
      final val = res.first.values.first?.toString().toLowerCase();
      return val == 'ok';
    } catch (_) {
      return false;
    }
  }

  Future<void> close() async {
    if (_db != null && _db!.isOpen) {
      await _db!.close();
      _db = null;
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE implements (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        hourly_rate_paise INTEGER NOT NULL CHECK(hourly_rate_paise > 0),
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE parties (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        reference TEXT NOT NULL DEFAULT '',
        phone TEXT,
        notes TEXT,
        is_archived INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE invoices (
        id TEXT PRIMARY KEY,
        invoice_number TEXT NOT NULL UNIQUE,
        party_id TEXT NOT NULL,
        party_name_snapshot TEXT NOT NULL,
        party_reference_snapshot TEXT NOT NULL DEFAULT '',
        invoice_date TEXT NOT NULL,
        discount_amount_paise INTEGER NOT NULL DEFAULT 0,
        total_amount_paise INTEGER NOT NULL CHECK(total_amount_paise >= 0),
        created_at TEXT NOT NULL,
        FOREIGN KEY (party_id) REFERENCES parties(id) ON DELETE RESTRICT
      )
    ''');

    await db.execute('''
      CREATE TABLE work_entries (
        id TEXT PRIMARY KEY,
        party_id TEXT NOT NULL,
        work_type TEXT NOT NULL,
        implement_id TEXT,
        implement_name_snapshot TEXT NOT NULL,
        purpose TEXT,
        duration_minutes INTEGER,
        trip_count INTEGER,
        rate_snapshot_paise INTEGER NOT NULL CHECK(rate_snapshot_paise >= 0),
        total_amount_paise INTEGER NOT NULL CHECK(total_amount_paise >= 0),
        work_date TEXT NOT NULL,
        invoice_id TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY (party_id) REFERENCES parties(id) ON DELETE RESTRICT,
        FOREIGN KEY (implement_id) REFERENCES implements(id) ON DELETE SET NULL,
        FOREIGN KEY (invoice_id) REFERENCES invoices(id) ON DELETE SET NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE invoice_items (
        id TEXT PRIMARY KEY,
        invoice_id TEXT NOT NULL,
        work_entry_id TEXT NOT NULL UNIQUE,
        work_name_snapshot TEXT NOT NULL,
        work_type TEXT NOT NULL,
        duration_minutes INTEGER,
        trip_count INTEGER,
        unit_rate_snapshot_paise INTEGER NOT NULL,
        amount_paise INTEGER NOT NULL,
        work_date TEXT NOT NULL,
        FOREIGN KEY (invoice_id) REFERENCES invoices(id) ON DELETE CASCADE,
        FOREIGN KEY (work_entry_id) REFERENCES work_entries(id) ON DELETE RESTRICT
      )
    ''');

    await db.execute('''
      CREATE TABLE payments (
        id TEXT PRIMARY KEY,
        invoice_id TEXT NOT NULL,
        party_id TEXT NOT NULL,
        amount_paise INTEGER NOT NULL CHECK(amount_paise > 0),
        payment_method TEXT NOT NULL,
        payment_date TEXT NOT NULL,
        notes TEXT,
        tally_batch_id TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY (invoice_id) REFERENCES invoices(id) ON DELETE RESTRICT,
        FOREIGN KEY (party_id) REFERENCES parties(id) ON DELETE RESTRICT
      )
    ''');

    await db.execute('''
      CREATE TABLE app_notifications (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        message TEXT NOT NULL,
        category TEXT NOT NULL,
        is_read INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('CREATE INDEX idx_work_party ON work_entries(party_id)');
    await db.execute('CREATE INDEX idx_work_date ON work_entries(work_date)');
    await db.execute('CREATE INDEX idx_work_invoice ON work_entries(invoice_id)');
    await db.execute('CREATE INDEX idx_invoices_party ON invoices(party_id)');
    await db.execute('CREATE INDEX idx_invoices_date ON invoices(invoice_date)');
    await db.execute('CREATE INDEX idx_payments_invoice ON payments(invoice_id)');
    await db.execute('CREATE INDEX idx_payments_party ON payments(party_id)');
    await db.execute('CREATE UNIQUE INDEX idx_payments_tally_batch ON payments(tally_batch_id, invoice_id) WHERE tally_batch_id IS NOT NULL');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute(
        'ALTER TABLE invoices ADD COLUMN discount_amount_paise INTEGER NOT NULL DEFAULT 0',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // IMPLEMENTS CRUD
  // ---------------------------------------------------------------------------

  Future<List<ImplementModel>> getImplements({bool activeOnly = true}) async {
    final db = await database;
    final rows = await db.query(
      'implements',
      where: activeOnly ? 'is_active = 1' : null,
      orderBy: 'created_at ASC',
    );
    return rows.map(ImplementModel.fromMap).toList();
  }

  Future<void> insertImplement(ImplementModel implement) async {
    final db = await database;
    await db.insert('implements', implement.toMap(), conflictAlgorithm: ConflictAlgorithm.abort);
  }

  Future<void> updateImplement(ImplementModel implement) async {
    final db = await database;
    await db.update(
      'implements',
      implement.toMap(),
      where: 'id = ?',
      whereArgs: [implement.id],
    );
  }

  /// Soft-deletes (deactivates) an implement so historical work records remain intact.
  Future<void> deactivateImplement(String id) async {
    final db = await database;
    await db.update(
      'implements',
      {
        'is_active': 0,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ---------------------------------------------------------------------------
  // PARTIES CRUD
  // ---------------------------------------------------------------------------

  Future<List<PartyModel>> getParties({bool includeArchived = false}) async {
    final db = await database;
    final rows = await db.query(
      'parties',
      where: includeArchived ? null : 'is_archived = 0',
      orderBy: 'name COLLATE NOCASE ASC',
    );
    return rows.map(PartyModel.fromMap).toList();
  }

  Future<PartyModel?> getPartyById(String id) async {
    final db = await database;
    final rows = await db.query('parties', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return PartyModel.fromMap(rows.first);
  }

  Future<void> insertParty(PartyModel party) async {
    final db = await database;
    await db.insert('parties', party.toMap(), conflictAlgorithm: ConflictAlgorithm.abort);
  }

  Future<void> updateParty(PartyModel party) async {
    final db = await database;
    await db.update('parties', party.toMap(), where: 'id = ?', whereArgs: [party.id]);
  }

  Future<bool> partyHasHistory(String partyId) async {
    final db = await database;
    final workCount = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM work_entries WHERE party_id = ?', [partyId]),
        ) ??
        0;
    final invoiceCount = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM invoices WHERE party_id = ?', [partyId]),
        ) ??
        0;
    return workCount > 0 || invoiceCount > 0;
  }

  Future<void> archiveOrDeleteParty(String partyId) async {
    final db = await database;
    final hasHistory = await partyHasHistory(partyId);
    if (hasHistory) {
      await db.update(
        'parties',
        {
          'is_archived': 1,
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [partyId],
      );
    } else {
      await db.delete('parties', where: 'id = ?', whereArgs: [partyId]);
    }
  }

  // ---------------------------------------------------------------------------
  // WORK ENTRIES CRUD
  // ---------------------------------------------------------------------------

  Future<List<WorkModel>> getWorkEntries({String? partyId, bool? unbilledOnly}) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <dynamic>[];

    if (partyId != null) {
      whereParts.add('party_id = ?');
      args.add(partyId);
    }
    if (unbilledOnly == true) {
      whereParts.add('invoice_id IS NULL');
    } else if (unbilledOnly == false) {
      whereParts.add('invoice_id IS NOT NULL');
    }

    final rows = await db.query(
      'work_entries',
      where: whereParts.isEmpty ? null : whereParts.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'work_date DESC, created_at DESC',
    );
    return rows.map(WorkModel.fromMap).toList();
  }

  Future<void> insertWorkEntry(WorkModel work) async {
    final db = await database;
    await db.insert('work_entries', work.toMap(), conflictAlgorithm: ConflictAlgorithm.abort);
  }

  Future<void> updateWorkEntry(WorkModel work) async {
    final db = await database;
    await db.transaction((txn) async {
      final existingRows = await txn.query('work_entries', where: 'id = ?', whereArgs: [work.id]);
      if (existingRows.isEmpty) {
        throw StateError('Work entry not found.');
      }
      final existing = WorkModel.fromMap(existingRows.first);
      if (existing.isBilled) {
        throw StateError('Billed work entries cannot be edited directly. Create a new entry or adjustment.');
      }
      await txn.update('work_entries', work.toMap(), where: 'id = ?', whereArgs: [work.id]);
    });
  }

  Future<void> deleteWorkEntry(String workId) async {
    final db = await database;
    await db.transaction((txn) async {
      final existingRows = await txn.query('work_entries', where: 'id = ?', whereArgs: [workId]);
      if (existingRows.isEmpty) return;
      final existing = WorkModel.fromMap(existingRows.first);
      if (existing.isBilled) {
        throw StateError('Cannot delete a work entry that has already been included in an invoice.');
      }
      await txn.delete('work_entries', where: 'id = ?', whereArgs: [workId]);
    });
  }

  // ---------------------------------------------------------------------------
  // INVOICES & LINE ITEMS
  // ---------------------------------------------------------------------------

  Future<String> generateNextInvoiceNumber(Transaction txn) async {
    final now = DateTime.now();
    final datePart =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    final count = Sqflite.firstIntValue(
          await txn.rawQuery('SELECT COUNT(*) FROM invoices'),
        ) ??
        0;
    final seq = (count + 1).toString().padLeft(4, '0');
    final candidate = 'TN-$datePart-$seq';

    final dup = Sqflite.firstIntValue(
          await txn.rawQuery('SELECT COUNT(*) FROM invoices WHERE invoice_number = ?', [candidate]),
        ) ??
        0;
    if (dup == 0) return candidate;
    return 'TN-$datePart-${IdGenerator.nextId().substring(0, 6).toUpperCase()}';
  }

  Future<InvoiceModel> generateInvoice({
    required PartyModel party,
    required List<WorkModel> selectedWorks,
    int discountAmountPaise = 0,
    DateTime? invoiceDate,
  }) async {
    if (selectedWorks.isEmpty) {
      throw ArgumentError('Select at least one unbilled work entry to generate an invoice.');
    }
    if (discountAmountPaise < 0) {
      throw ArgumentError('Discount amount cannot be negative.');
    }

    final db = await database;
    return db.transaction((txn) async {
      final now = DateTime.now();
      final invDate = invoiceDate ?? now;
      final invoiceId = IdGenerator.nextId();
      final invoiceNumber = await generateNextInvoiceNumber(txn);

      int subtotalPaise = 0;
      final items = <InvoiceItemModel>[];

      for (final w in selectedWorks) {
        if (w.partyId != party.id) {
          throw StateError('Work entry "${w.displayWorkName}" does not belong to ${party.name}.');
        }
        // Re-verify from DB inside transaction to guarantee no double billing.
        final freshRows = await txn.query('work_entries', where: 'id = ?', whereArgs: [w.id]);
        if (freshRows.isEmpty) {
          throw StateError('Work entry no longer exists.');
        }
        final freshWork = WorkModel.fromMap(freshRows.first);
        if (freshWork.isBilled) {
          throw StateError('Work entry "${freshWork.displayWorkName}" is already billed.');
        }

        subtotalPaise += freshWork.totalAmountPaise;
        items.add(
          InvoiceItemModel(
            id: IdGenerator.nextId(),
            invoiceId: invoiceId,
            workEntryId: freshWork.id,
            workNameSnapshot: freshWork.displayWorkName,
            workType: freshWork.workType,
            durationMinutes: freshWork.durationMinutes,
            tripCount: freshWork.tripCount,
            unitRateSnapshotPaise: freshWork.rateSnapshotPaise,
            amountPaise: freshWork.totalAmountPaise,
            workDate: freshWork.workDate,
          ),
        );
      }

      if (discountAmountPaise > subtotalPaise) {
        throw ArgumentError('Discount cannot exceed the subtotal amount.');
      }
      final totalPaise = subtotalPaise - discountAmountPaise;

      final invoice = InvoiceModel(
        id: invoiceId,
        invoiceNumber: invoiceNumber,
        partyId: party.id,
        partyNameSnapshot: party.name,
        partyReferenceSnapshot: party.reference,
        invoiceDate: invDate.toIso8601String(),
        discountAmountPaise: discountAmountPaise,
        totalAmountPaise: totalPaise,
        createdAt: now.toIso8601String(),
      );

      await txn.insert('invoices', invoice.toMap(), conflictAlgorithm: ConflictAlgorithm.abort);
      for (final item in items) {
        await txn.insert('invoice_items', item.toMap(), conflictAlgorithm: ConflictAlgorithm.abort);
        await txn.update(
          'work_entries',
          {
            'invoice_id': invoiceId,
            'updated_at': now.toIso8601String(),
          },
          where: 'id = ? AND invoice_id IS NULL',
          whereArgs: [item.workEntryId],
        );
      }

      return invoice;
    });
  }

  Future<List<InvoiceModel>> getInvoices({
    String? partyId,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <dynamic>[];

    if (partyId != null) {
      whereParts.add('party_id = ?');
      args.add(partyId);
    }
    if (startDate != null) {
      final startIso = DateTime(startDate.year, startDate.month, startDate.day).toIso8601String();
      whereParts.add('invoice_date >= ?');
      args.add(startIso);
    }
    if (endDate != null) {
      final endIso =
          DateTime(endDate.year, endDate.month, endDate.day, 23, 59, 59, 999).toIso8601String();
      whereParts.add('invoice_date <= ?');
      args.add(endIso);
    }

    final rows = await db.query(
      'invoices',
      where: whereParts.isEmpty ? null : whereParts.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'invoice_date DESC, created_at DESC',
    );
    return rows.map(InvoiceModel.fromMap).toList();
  }

  Future<List<InvoiceItemModel>> getInvoiceItems(String invoiceId) async {
    final db = await database;
    final rows = await db.query(
      'invoice_items',
      where: 'invoice_id = ?',
      whereArgs: [invoiceId],
      orderBy: 'work_date ASC',
    );
    return rows.map(InvoiceItemModel.fromMap).toList();
  }

  Future<List<InvoiceItemModel>> getAllInvoiceItems() async {
    final db = await database;
    final rows = await db.query('invoice_items');
    return rows.map(InvoiceItemModel.fromMap).toList();
  }

  Future<List<InvoiceItemModel>> getInvoiceItemsForParty(String partyId) async {
    final db = await database;
    final rows = await db.rawQuery(
      '''
      SELECT ii.* FROM invoice_items ii
      INNER JOIN invoices i ON i.id = ii.invoice_id
      WHERE i.party_id = ?
      ORDER BY ii.work_date ASC
      ''',
      [partyId],
    );
    return rows.map(InvoiceItemModel.fromMap).toList();
  }

  // ---------------------------------------------------------------------------
  // PAYMENTS
  // ---------------------------------------------------------------------------

  Future<List<PaymentModel>> getPayments({String? invoiceId, String? partyId}) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <dynamic>[];

    if (invoiceId != null) {
      whereParts.add('invoice_id = ?');
      args.add(invoiceId);
    }
    if (partyId != null) {
      whereParts.add('party_id = ?');
      args.add(partyId);
    }

    final rows = await db.query(
      'payments',
      where: whereParts.isEmpty ? null : whereParts.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'payment_date DESC, created_at DESC',
    );
    return rows.map(PaymentModel.fromMap).toList();
  }

  Future<int> getPaidAmountForInvoice(String invoiceId) async {
    final db = await database;
    final sum = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COALESCE(SUM(amount_paise), 0) FROM payments WHERE invoice_id = ?', [invoiceId]),
    );
    return sum ?? 0;
  }

  Future<void> recordPayment(PaymentModel payment) async {
    if (payment.amountPaise <= 0) {
      throw ArgumentError('Payment amount must be greater than zero.');
    }
    final db = await database;
    await db.transaction((txn) async {
      final invRows = await txn.query('invoices', where: 'id = ?', whereArgs: [payment.invoiceId]);
      if (invRows.isEmpty) {
        throw StateError('Invoice not found.');
      }
      final invoice = InvoiceModel.fromMap(invRows.first);

      final paidSoFar = Sqflite.firstIntValue(
            await txn.rawQuery(
              'SELECT COALESCE(SUM(amount_paise), 0) FROM payments WHERE invoice_id = ?',
              [payment.invoiceId],
            ),
          ) ??
          0;

      final remaining = invoice.totalAmountPaise - paidSoFar;
      if (remaining <= 0) {
        throw StateError('Invoice ${invoice.invoiceNumber} is already fully paid.');
      }
      if (payment.amountPaise > remaining) {
        throw ArgumentError('Payment exceeds remaining balance for ${invoice.invoiceNumber}.');
      }

      if (payment.tallyBatchId != null) {
        final existingBatch = Sqflite.firstIntValue(
              await txn.rawQuery(
                'SELECT COUNT(*) FROM payments WHERE tally_batch_id = ? AND invoice_id = ?',
                [payment.tallyBatchId, payment.invoiceId],
              ),
            ) ??
            0;
        if (existingBatch > 0) {
          return; // Idempotent guard against duplicate Tally confirmation
        }
      }

      await txn.insert('payments', payment.toMap(), conflictAlgorithm: ConflictAlgorithm.abort);
    });
  }

  /// Deletes all recorded payments for an invoice (used to untally a tallied bill).
  Future<int> deletePaymentsForInvoice(String invoiceId) async {
    final db = await database;
    return db.delete('payments', where: 'invoice_id = ?', whereArgs: [invoiceId]);
  }

  /// Records payments for selected billed work entries from Tally.
  /// Groups selected items by invoice and records exact payment up to remaining invoice balance.
  Future<int> recordTallyPayments({
    required String partyId,
    required List<WorkModel> selectedBilledWorks,
    required String paymentMethod,
    required DateTime paymentDate,
    required String tallyBatchId,
  }) async {
    if (selectedBilledWorks.isEmpty) return 0;

    final db = await database;
    return db.transaction((txn) async {
      final Map<String, int> amountByInvoice = {};
      for (final w in selectedBilledWorks) {
        if (w.invoiceId == null) continue;
        amountByInvoice[w.invoiceId!] = (amountByInvoice[w.invoiceId!] ?? 0) + w.totalAmountPaise;
      }

      int totalRecordedPaise = 0;
      final nowIso = DateTime.now().toIso8601String();
      final dateIso = paymentDate.toIso8601String();

      for (final entry in amountByInvoice.entries) {
        final invoiceId = entry.key;
        final requestedPaise = entry.value;

        final dupCount = Sqflite.firstIntValue(
              await txn.rawQuery(
                'SELECT COUNT(*) FROM payments WHERE tally_batch_id = ? AND invoice_id = ?',
                [tallyBatchId, invoiceId],
              ),
            ) ??
            0;
        if (dupCount > 0) continue;

        final invRows = await txn.query('invoices', where: 'id = ?', whereArgs: [invoiceId]);
        if (invRows.isEmpty) continue;
        final invoice = InvoiceModel.fromMap(invRows.first);

        final paidSoFar = Sqflite.firstIntValue(
              await txn.rawQuery(
                'SELECT COALESCE(SUM(amount_paise), 0) FROM payments WHERE invoice_id = ?',
                [invoiceId],
              ),
            ) ??
            0;
        final remaining = invoice.totalAmountPaise - paidSoFar;
        if (remaining <= 0) continue;

        final toPay = requestedPaise > remaining ? remaining : requestedPaise;
        if (toPay <= 0) continue;

        final payment = PaymentModel(
          id: IdGenerator.nextId(),
          invoiceId: invoiceId,
          partyId: partyId,
          amountPaise: toPay,
          paymentMethod: paymentMethod,
          paymentDate: dateIso,
          notes: 'Recorded via Tally',
          tallyBatchId: tallyBatchId,
          createdAt: nowIso,
        );

        await txn.insert('payments', payment.toMap(), conflictAlgorithm: ConflictAlgorithm.abort);
        totalRecordedPaise += toPay;
      }

      return totalRecordedPaise;
    });
  }

  // ---------------------------------------------------------------------------
  // NOTIFICATIONS
  // ---------------------------------------------------------------------------

  Future<List<NotificationModel>> getNotifications() async {
    final db = await database;
    final rows = await db.query('app_notifications', orderBy: 'created_at DESC');
    return rows.map(NotificationModel.fromMap).toList();
  }

  Future<void> insertNotification(NotificationModel notification) async {
    final db = await database;
    await db.insert('app_notifications', notification.toMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> markAllNotificationsRead() async {
    final db = await database;
    await db.update('app_notifications', {'is_read': 1});
  }

  Future<void> clearNotifications() async {
    final db = await database;
    await db.delete('app_notifications');
  }

  // ---------------------------------------------------------------------------
  // DASHBOARD AGGREGATIONS
  // ---------------------------------------------------------------------------

  Future<int> getTotalAmountEarnedPaise() async {
    final db = await database;
    return Sqflite.firstIntValue(
          await db.rawQuery('SELECT COALESCE(SUM(amount_paise), 0) FROM payments'),
        ) ??
        0;
  }

  Future<int> getTotalInvoicedPaise() async {
    final db = await database;
    return Sqflite.firstIntValue(
          await db.rawQuery('SELECT COALESCE(SUM(total_amount_paise), 0) FROM invoices'),
        ) ??
        0;
  }

  Future<int> getTotalUnbilledWorkPaise() async {
    final db = await database;
    return Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COALESCE(SUM(total_amount_paise), 0) FROM work_entries WHERE invoice_id IS NULL',
          ),
        ) ??
        0;
  }

  Future<int> getTotalRunTimeMinutes() async {
    final db = await database;
    return Sqflite.firstIntValue(
          await db.rawQuery(
            "SELECT COALESCE(SUM(duration_minutes), 0) FROM work_entries WHERE work_type = ?",
            [AppConstants.workTypeImplement],
          ),
        ) ??
        0;
  }

  Future<Map<String, int>> getTableCounts() async {
    final db = await database;
    final tables = ['parties', 'implements', 'work_entries', 'invoices', 'invoice_items', 'payments'];
    final counts = <String, int>{};
    for (final t in tables) {
      counts[t] = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $t')) ?? 0;
    }
    return counts;
  }

  // ---------------------------------------------------------------------------
  // BACKUP & RESTORE SNAPSHOTS
  // ---------------------------------------------------------------------------

  Future<Map<String, List<Map<String, dynamic>>>> exportAllTables() async {
    final db = await database;
    return db.transaction((txn) async {
      return {
        'implements': await txn.query('implements', orderBy: 'created_at ASC'),
        'parties': await txn.query('parties', orderBy: 'created_at ASC'),
        'invoices': await txn.query('invoices', orderBy: 'created_at ASC'),
        'work_entries': await txn.query('work_entries', orderBy: 'created_at ASC'),
        'invoice_items': await txn.query('invoice_items'),
        'payments': await txn.query('payments', orderBy: 'created_at ASC'),
        'app_notifications': await txn.query('app_notifications', orderBy: 'created_at ASC'),
      };
    });
  }

  Future<void> clearAllData() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('payments');
      await txn.delete('invoice_items');
      await txn.delete('work_entries');
      await txn.delete('invoices');
      await txn.delete('parties');
      await txn.delete('implements');
      await txn.delete('app_notifications');
    });
  }

  Future<Map<String, int>> restoreReplace(Map<String, dynamic> dbData) async {
    final db = await database;
    final inserted = <String, int>{};

    await db.transaction((txn) async {
      await txn.delete('payments');
      await txn.delete('invoice_items');
      await txn.delete('work_entries');
      await txn.delete('invoices');
      await txn.delete('parties');
      await txn.delete('implements');
      await txn.delete('app_notifications');

      const order = [
        'implements',
        'parties',
        'invoices',
        'work_entries',
        'invoice_items',
        'payments',
        'app_notifications',
      ];

      for (final table in order) {
        final rows = (dbData[table] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
        int count = 0;
        for (final row in rows) {
          await txn.insert(table, Map<String, dynamic>.from(row), conflictAlgorithm: ConflictAlgorithm.abort);
          count++;
        }
        inserted[table] = count;
      }

      final fkErrors = await txn.rawQuery('PRAGMA foreign_key_check');
      if (fkErrors.isNotEmpty) {
        throw StateError('Foreign key integrity check failed after restore.');
      }
    });

    return inserted;
  }

  Future<({Map<String, int> inserted, Map<String, int> skipped})> restoreMerge(
    Map<String, dynamic> dbData,
  ) async {
    final db = await database;
    final inserted = <String, int>{};
    final skipped = <String, int>{};

    await db.transaction((txn) async {
      Future<Set<String>> existingIds(String table) async {
        final rows = await txn.rawQuery('SELECT id FROM $table');
        return rows.map((r) => r['id'] as String).toSet();
      }

      final existingImplIds = await existingIds('implements');
      final existingPartyIds = await existingIds('parties');
      final existingInvoiceIds = await existingIds('invoices');
      final existingInvoiceNumbers = (await txn.rawQuery('SELECT invoice_number FROM invoices'))
          .map((r) => r['invoice_number'] as String)
          .toSet();
      final existingWorkIds = await existingIds('work_entries');
      final existingItemIds = await existingIds('invoice_items');
      final existingItemWorkIds = (await txn.rawQuery('SELECT work_entry_id FROM invoice_items'))
          .map((r) => r['work_entry_id'] as String)
          .toSet();
      final existingPaymentIds = await existingIds('payments');
      final existingNotifIds = await existingIds('app_notifications');

      Future<void> mergeSimple(String table, Set<String> seenIds) async {
        final rows = (dbData[table] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
        int ins = 0;
        int skp = 0;
        for (final raw in rows) {
          final row = Map<String, dynamic>.from(raw);
          final id = row['id'] as String;
          if (seenIds.contains(id)) {
            skp++;
            continue;
          }
          await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.abort);
          seenIds.add(id);
          ins++;
        }
        inserted[table] = ins;
        skipped[table] = skp;
      }

      await mergeSimple('implements', existingImplIds);
      await mergeSimple('parties', existingPartyIds);

      // Invoices: avoid duplicate IDs or duplicate invoice numbers
      final invRows = (dbData['invoices'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
      int invIns = 0;
      int invSkp = 0;
      final skippedInvoiceIds = <String>{};
      for (final raw in invRows) {
        final row = Map<String, dynamic>.from(raw);
        final id = row['id'] as String;
        final invNum = row['invoice_number'] as String;
        if (existingInvoiceIds.contains(id) || existingInvoiceNumbers.contains(invNum)) {
          invSkp++;
          skippedInvoiceIds.add(id);
          continue;
        }
        await txn.insert('invoices', row, conflictAlgorithm: ConflictAlgorithm.abort);
        existingInvoiceIds.add(id);
        existingInvoiceNumbers.add(invNum);
        invIns++;
      }
      inserted['invoices'] = invIns;
      skipped['invoices'] = invSkp;

      // Work entries
      final workRows = (dbData['work_entries'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
      int workIns = 0;
      int workSkp = 0;
      for (final raw in workRows) {
        final row = Map<String, dynamic>.from(raw);
        final id = row['id'] as String;
        if (existingWorkIds.contains(id)) {
          workSkp++;
          continue;
        }
        final implId = row['implement_id'] as String?;
        if (implId != null && !existingImplIds.contains(implId)) {
          row['implement_id'] = null;
        }
        final invId = row['invoice_id'] as String?;
        if (invId != null && !existingInvoiceIds.contains(invId)) {
          row['invoice_id'] = null;
        }
        await txn.insert('work_entries', row, conflictAlgorithm: ConflictAlgorithm.abort);
        existingWorkIds.add(id);
        workIns++;
      }
      inserted['work_entries'] = workIns;
      skipped['work_entries'] = workSkp;

      // Invoice items
      final itemRows = (dbData['invoice_items'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
      int itemIns = 0;
      int itemSkp = 0;
      for (final raw in itemRows) {
        final row = Map<String, dynamic>.from(raw);
        final id = row['id'] as String;
        final invId = row['invoice_id'] as String;
        final workId = row['work_entry_id'] as String;
        if (existingItemIds.contains(id) ||
            skippedInvoiceIds.contains(invId) ||
            !existingInvoiceIds.contains(invId) ||
            existingItemWorkIds.contains(workId)) {
          itemSkp++;
          continue;
        }
        await txn.insert('invoice_items', row, conflictAlgorithm: ConflictAlgorithm.abort);
        existingItemIds.add(id);
        existingItemWorkIds.add(workId);
        itemIns++;
      }
      inserted['invoice_items'] = itemIns;
      skipped['invoice_items'] = itemSkp;

      // Payments
      final payRows = (dbData['payments'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
      int payIns = 0;
      int paySkp = 0;
      for (final raw in payRows) {
        final row = Map<String, dynamic>.from(raw);
        final id = row['id'] as String;
        final invId = row['invoice_id'] as String;
        if (existingPaymentIds.contains(id) ||
            skippedInvoiceIds.contains(invId) ||
            !existingInvoiceIds.contains(invId)) {
          paySkp++;
          continue;
        }
        await txn.insert('payments', row, conflictAlgorithm: ConflictAlgorithm.abort);
        existingPaymentIds.add(id);
        payIns++;
      }
      inserted['payments'] = payIns;
      skipped['payments'] = paySkp;

      await mergeSimple('app_notifications', existingNotifIds);

      final fkErrors = await txn.rawQuery('PRAGMA foreign_key_check');
      if (fkErrors.isNotEmpty) {
        throw StateError('Foreign key integrity check failed after merge restore.');
      }
    });

    return (inserted: inserted, skipped: skipped);
  }
}

