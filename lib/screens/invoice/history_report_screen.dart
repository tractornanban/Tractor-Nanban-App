import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/constants/app_colors.dart';
import '../../core/utils/formatters.dart';
import '../../models/invoice_item_model.dart';
import '../../models/invoice_model.dart';
import '../../models/work_model.dart';
import '../../providers/app_provider.dart';
import '../../services/excel_service.dart';
import '../../widgets/custom_app_bar.dart';
import 'invoice_detail_screen.dart';

enum _WorkReportSort {
  addedNewest('Added (Newest)'),
  addedOldest('Added (Oldest)'),
  workDateNewest('Date (Newest)'),
  workDateOldest('Date (Oldest)'),
  amountHighLow('Amount (High → Low)'),
  amountLowHigh('Amount (Low → High)'),
  partyAZ('Party (A → Z)');

  final String label;
  const _WorkReportSort(this.label);
}

class HistoryReportScreen extends StatefulWidget {
  const HistoryReportScreen({super.key});

  @override
  State<HistoryReportScreen> createState() => _HistoryReportScreenState();
}

class _HistoryReportScreenState extends State<HistoryReportScreen> {
  int _selectedTab = 0; // 0 = Invoice Report, 1 = Work Report
  _WorkReportSort _workSort = _WorkReportSort.addedNewest;
  DateTime? _startDate;
  DateTime? _endDate;
  List<InvoiceModel>? _filteredInvoices;
  Map<String, List<InvoiceItemModel>> _itemsByInvoice = {};
  List<WorkModel> _allWorks = [];
  Map<String, String> _partyNamesById = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _applyFilter();
  }

  Future<void> _applyFilter() async {
    setState(() => _loading = true);
    final provider = context.read<AppProvider>();
    final invoices = await provider.db.getInvoices(
      startDate: _startDate,
      endDate: _endDate,
    );
    final allItems = await provider.db.getAllInvoiceItems();
    final allWorks = await provider.db.getWorkEntries();
    final allParties = await provider.db.getParties(includeArchived: true);

    final grouped = <String, List<InvoiceItemModel>>{};
    for (final item in allItems) {
      grouped.putIfAbsent(item.invoiceId, () => []).add(item);
    }
    final partyNames = <String, String>{
      for (final p in allParties) p.id: p.displayName,
    };

    if (mounted) {
      setState(() {
        _filteredInvoices = invoices;
        _itemsByInvoice = grouped;
        _allWorks = allWorks;
        _partyNamesById = partyNames;
        _loading = false;
      });
    }
  }

  List<WorkModel> _filteredAndSortedWorks() {
    final startDay = _startDate != null
        ? DateTime(_startDate!.year, _startDate!.month, _startDate!.day)
        : null;
    final endDay = _endDate != null
        ? DateTime(_endDate!.year, _endDate!.month, _endDate!.day)
        : null;

    final filtered = _allWorks.where((w) {
      if (startDay == null || endDay == null) return true;
      final dt = DateTime.tryParse(w.workDate);
      if (dt == null) return false;
      final day = DateTime(dt.year, dt.month, dt.day);
      return !day.isBefore(startDay) && !day.isAfter(endDay);
    }).toList();

    filtered.sort((a, b) {
      switch (_workSort) {
        case _WorkReportSort.addedNewest:
          return b.createdAt.compareTo(a.createdAt);
        case _WorkReportSort.addedOldest:
          return a.createdAt.compareTo(b.createdAt);
        case _WorkReportSort.workDateNewest:
          final cmp = b.workDate.compareTo(a.workDate);
          return cmp != 0 ? cmp : b.createdAt.compareTo(a.createdAt);
        case _WorkReportSort.workDateOldest:
          final cmp = a.workDate.compareTo(b.workDate);
          return cmp != 0 ? cmp : a.createdAt.compareTo(b.createdAt);
        case _WorkReportSort.amountHighLow:
          final cmp = b.totalAmountPaise.compareTo(a.totalAmountPaise);
          return cmp != 0 ? cmp : b.createdAt.compareTo(a.createdAt);
        case _WorkReportSort.amountLowHigh:
          final cmp = a.totalAmountPaise.compareTo(b.totalAmountPaise);
          return cmp != 0 ? cmp : a.createdAt.compareTo(b.createdAt);
        case _WorkReportSort.partyAZ:
          final nameA = (_partyNamesById[a.partyId] ?? '').toLowerCase();
          final nameB = (_partyNamesById[b.partyId] ?? '').toLowerCase();
          final cmp = nameA.compareTo(nameB);
          return cmp != 0 ? cmp : b.createdAt.compareTo(a.createdAt);
      }
    });
    return filtered;
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDateRange: (_startDate != null && _endDate != null)
          ? DateTimeRange(start: _startDate!, end: _endDate!)
          : DateTimeRange(start: now.subtract(const Duration(days: 30)), end: now),
    );
    if (range != null) {
      setState(() {
        _startDate = range.start;
        _endDate = range.end;
      });
      await _applyFilter();
    }
  }

  Future<void> _exportExcel(AppProvider provider) async {
    final invoices = _filteredInvoices ?? const [];
    final works = _filteredAndSortedWorks();
    if (invoices.isEmpty && works.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No data to export for the selected period.'),
          backgroundColor: AppColors.pendingRed,
        ),
      );
      return;
    }

    try {
      final paidByInvoice = <String, int>{
        for (final inv in invoices)
          inv.id: provider.getPaidAmountForInvoiceSync(inv.id),
      };
      final bytes = ExcelService().buildHistoryReportXlsx(
        invoices: invoices,
        itemsByInvoice: _itemsByInvoice,
        paidByInvoicePaise: paidByInvoice,
        works: works,
        partyNamesById: _partyNamesById,
        dateFormat: provider.dateFormat,
      );
      final stamp = DateTime.now().toIso8601String().split('T').first;
      final fileName = 'TractorNanban_Report_$stamp.xlsx';

      if (!mounted) return;
      final action = await showModalBottomSheet<String>(
        context: context,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Excel Ready: $fileName',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  '${invoices.length} invoices • ${works.length} work entries',
                  style: const TextStyle(color: AppColors.secondaryText, fontSize: 13),
                ),
                const SizedBox(height: 14),
                ElevatedButton.icon(
                  onPressed: () => Navigator.of(ctx).pop('save'),
                  icon: const Icon(Icons.save_alt_rounded),
                  label: const Text('Save to Device Storage'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(ctx).pop('share'),
                  icon: const Icon(Icons.share_rounded),
                  label: const Text('Share Excel (.xlsx)'),
                ),
              ],
            ),
          ),
        ),
      );

      if (action == 'save') {
        final savedUri = await FilePicker.saveFile(
          dialogTitle: 'Save Excel Report',
          fileName: fileName,
          bytes: bytes,
        );
        if (savedUri != null && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Excel saved: $fileName'),
              backgroundColor: AppColors.primaryGreen,
            ),
          );
        }
      } else if (action == 'share') {
        final tempDir = await getTemporaryDirectory();
        final tempFile = File(p.join(tempDir.path, fileName));
        await tempFile.writeAsBytes(bytes, flush: true);
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(tempFile.path)],
            text: 'Tractor Nanban Report ($fileName)',
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Excel export failed: $e'),
            backgroundColor: AppColors.pendingRed,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const CustomAppBar(showBackButton: true),
      body: Consumer<AppProvider>(
        builder: (context, provider, _) {
          final s = provider.strings;
          final invoices = _filteredInvoices ?? [];
          final rangeLabel = (_startDate != null && _endDate != null)
              ? '${Formatters.formatDate(_startDate!, pattern: provider.dateFormat)} - ${Formatters.formatDate(_endDate!, pattern: provider.dateFormat)}'
              : s.selectDateRange;

          return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.historyReport,
                        style: const TextStyle(
                          color: AppColors.primaryGreen,
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _loading ? null : () => _exportExcel(provider),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primaryGreen,
                        side: const BorderSide(color: AppColors.primaryGreen),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      ),
                      icon: const Icon(Icons.table_view_rounded, size: 18),
                      label: const Text(
                        'Excel',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Section Toggle: Invoice Report / Work Report
                Row(
                  children: [
                    Expanded(
                      child: _ReportTabButton(
                        label: s.invoiceReport,
                        isSelected: _selectedTab == 0,
                        onTap: () => setState(() => _selectedTab = 0),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _ReportTabButton(
                        label: s.workReport,
                        isSelected: _selectedTab == 1,
                        onTap: () => setState(() => _selectedTab = 1),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Date range selector & filter
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _pickDateRange,
                        icon: const Icon(Icons.calendar_month_outlined, color: AppColors.primaryText),
                        label: Text(
                          rangeLabel,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppColors.primaryText),
                        ),
                      ),
                    ),
                    if (_startDate != null) ...[
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: 'Clear Filter',
                        icon: const Icon(Icons.clear, color: AppColors.pendingRed),
                        onPressed: () async {
                          setState(() {
                            _startDate = null;
                            _endDate = null;
                          });
                          await _applyFilter();
                        },
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 14),

                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _selectedTab == 1
                          ? _buildWorkReportTab(provider)
                          : _buildInvoiceReportTab(invoices, provider),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildInvoiceReportTab(List<InvoiceModel> invoices, AppProvider provider) {
    final s = provider.strings;
    if (invoices.isEmpty) {
      return Center(
        child: Text(
          s.noInvoicesFound,
          style: const TextStyle(color: AppColors.secondaryText, fontSize: 14.5),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _applyFilter,
      child: ListView.separated(
        itemCount: invoices.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final inv = invoices[index];
          final items = _itemsByInvoice[inv.id] ?? [];
          final invDt = DateTime.tryParse(inv.invoiceDate) ?? DateTime.now();

          return Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => InvoiceDetailScreen(invoice: inv),
                  ),
                );
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                inv.partyNameSnapshot,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primaryText,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${inv.invoiceNumber} • ${Formatters.formatTime(invDt, use24Hour: provider.use24Hour)}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: AppColors.secondaryText,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              Formatters.formatPaise(inv.totalAmountPaise),
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: AppColors.earningsGreen,
                              ),
                            ),
                            Text(
                              Formatters.formatDate(
                                invDt,
                                pattern: provider.dateFormat,
                              ),
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.secondaryText,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(width: 6),
                        const Icon(Icons.chevron_right, color: AppColors.secondaryText),
                      ],
                    ),
                    if (items.isNotEmpty) ...[
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Divider(height: 1),
                      ),
                      ...items.map(
                        (item) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            children: [
                              Expanded(
                                flex: 4,
                                child: Text(
                                  item.workNameSnapshot,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.primaryText,
                                  ),
                                ),
                              ),
                              Expanded(
                                flex: 2,
                                child: Text(
                                  item.displayQuantityOrDuration,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.pendingRed,
                                  ),
                                ),
                              ),
                              Expanded(
                                flex: 2,
                                child: Text(
                                  Formatters.formatPaise(item.amountPaise),
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.earningsGreen,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildWorkReportTab(AppProvider provider) {
    final s = provider.strings;
    final works = _filteredAndSortedWorks();
    if (works.isEmpty) {
      return Center(
        child: Text(
          s.noWorkEntriesFound,
          style: const TextStyle(color: AppColors.secondaryText, fontSize: 14.5),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Work Entries (${works.length})',
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryText,
              ),
            ),
            PopupMenuButton<_WorkReportSort>(
              initialValue: _workSort,
              onSelected: (opt) => setState(() => _workSort = opt),
              itemBuilder: (context) => _WorkReportSort.values
                  .map(
                    (opt) => PopupMenuItem<_WorkReportSort>(
                      value: opt,
                      child: Row(
                        children: [
                          Icon(
                            opt == _workSort ? Icons.check_rounded : Icons.sort_rounded,
                            size: 18,
                            color: opt == _workSort
                                ? AppColors.primaryGreen
                                : AppColors.secondaryText,
                          ),
                          const SizedBox(width: 8),
                          Text(opt.label),
                        ],
                      ),
                    ),
                  )
                  .toList(),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.surfaceLight,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.sort_rounded, size: 16, color: AppColors.primaryGreen),
                    const SizedBox(width: 5),
                    Text(
                      'Order: ${_workSort.label}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primaryText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _applyFilter,
            child: ListView.separated(
              itemCount: works.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final w = works[index];
                final partyName = _partyNamesById[w.partyId] ?? 'Unknown Party';
                final workDt = DateTime.tryParse(w.workDate) ?? DateTime.now();

                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.borderLight),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 4,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              partyName,
                              style: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primaryText,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              w.displayWorkName,
                              style: const TextStyle(
                                fontSize: 13.5,
                                color: AppColors.secondaryText,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          w.displayQuantityForInvoice,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AppColors.pendingRed,
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              Formatters.formatPaise(w.totalAmountPaise),
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: AppColors.earningsGreen,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              Formatters.formatDate(workDt, pattern: provider.dateFormat),
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.secondaryText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _ReportTabButton extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _ReportTabButton({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isSelected ? AppColors.primaryGreen : AppColors.surfaceLight,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected ? AppColors.primaryGreen : AppColors.borderLight,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              color: isSelected ? Colors.white : AppColors.primaryText,
            ),
          ),
        ),
      ),
    );
  }
}

