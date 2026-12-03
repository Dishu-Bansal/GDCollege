/// One logged-in account's share of an activity during the day.
///
/// [account] is the email of the logged-in user who performed the activity
/// (the `changedBy` value on the underlying audit/stock logs). An empty
/// account string means the actor was not recorded for those entries (for
/// example unattributed historical activity) and is rendered as
/// "Unknown account". [amount] is that account's contribution.
typedef AccountAmount = ({String account, int amount});

/// Converts an account → amount tally into a [List] of [AccountAmount]s,
/// sorted descending by amount (ties broken alphabetically by account).
List<AccountAmount> accountSharesFromTally(Map<String, int> tally) {
  final shares =
      <AccountAmount>[
        for (final e in tally.entries)
          if (e.value > 0) (account: e.key, amount: e.value),
      ]..sort((a, b) {
        final byAmount = b.amount.compareTo(a.amount);
        return byAmount != 0 ? byAmount : a.account.compareTo(b.account);
      });
  return shares;
}

/// Aggregated activity counts for a single calendar day.
///
/// Each activity total has a matching account-wise breakdown
/// ([AccountAmount] list) whose entries sum to that total.
class HomeAnalytics {
  /// The IST calendar day these counts describe (midnight, device zone).
  final DateTime day;

  // Students
  final int studentsCreated;
  final int studentsUpdated;
  final int studentsDeleted;

  // Staff
  final int staffCreated;
  final int staffUpdated;
  final int staffDeleted;

  // Stock
  final int inspectionsDone;
  final int itemsAdded;
  final int itemsRemoved;
  final int itemsDeleted;
  final int assignmentsDone;

  // Student Docs
  final int docsStocked;
  final int docsIssued;

  // Fees (active receipts only — cancelled rows are void).
  final double feesReceived;
  final int feesReceipts;

  /// Collected rupees per payment mode for the day.
  final Map<String, double> feesByMode;

  /// Receipt counts per payment mode for the day.
  final Map<String, int> feesModeCounts;

  /// Collected rupees per fee head for the day (Tuition Fee, Practical, …).
  final Map<String, double> feesByHead;

  /// Receipt counts per fee head for the day.
  final Map<String, int> feesHeadCounts;

  /// Fee head → payment mode → rupees: the head-wise breakup with the payment
  /// type as its subdivision, and the source of the total row's mode lines.
  final Map<String, Map<String, double>> feesHeadMode;

  /// Fee head → payment mode → receipt count for the same subdivision.
  final Map<String, Map<String, int>> feesHeadModeCounts;

  // Account-wise breakdowns (per-account share of each total above).
  final List<AccountAmount> studentsCreatedAccounts;
  final List<AccountAmount> studentsUpdatedAccounts;
  final List<AccountAmount> studentsDeletedAccounts;
  final List<AccountAmount> staffCreatedAccounts;
  final List<AccountAmount> staffUpdatedAccounts;
  final List<AccountAmount> staffDeletedAccounts;
  final List<AccountAmount> inspectionsAccounts;
  final List<AccountAmount> itemsAddedAccounts;
  final List<AccountAmount> itemsRemovedAccounts;
  final List<AccountAmount> itemsDeletedAccounts;
  final List<AccountAmount> assignmentsAccounts;
  final List<AccountAmount> docsStockedAccounts;
  final List<AccountAmount> docsIssuedAccounts;


  const HomeAnalytics({
    required this.day,
    this.studentsCreated = 0,
    this.studentsUpdated = 0,
    this.studentsDeleted = 0,
    this.staffCreated = 0,
    this.staffUpdated = 0,
    this.staffDeleted = 0,
    this.inspectionsDone = 0,
    this.itemsAdded = 0,
    this.itemsRemoved = 0,
    this.itemsDeleted = 0,
    this.assignmentsDone = 0,
    this.docsStocked = 0,
    this.docsIssued = 0,
    this.feesReceived = 0,
    this.feesReceipts = 0,
    this.feesByMode = const {},
    this.feesModeCounts = const {},
    this.feesByHead = const {},
    this.feesHeadCounts = const {},
    this.feesHeadMode = const {},
    this.feesHeadModeCounts = const {},
    this.studentsCreatedAccounts = const [],
    this.studentsUpdatedAccounts = const [],
    this.studentsDeletedAccounts = const [],
    this.staffCreatedAccounts = const [],
    this.staffUpdatedAccounts = const [],
    this.staffDeletedAccounts = const [],
    this.inspectionsAccounts = const [],
    this.itemsAddedAccounts = const [],
    this.itemsRemovedAccounts = const [],
    this.itemsDeletedAccounts = const [],
    this.assignmentsAccounts = const [],
    this.docsStockedAccounts = const [],
    this.docsIssuedAccounts = const [],

  });

  int get studentEvents => studentsCreated + studentsUpdated + studentsDeleted;

  int get staffEvents => staffCreated + staffUpdated + staffDeleted;

  bool get hasAnyActivity =>
      studentEvents > 0 ||
      staffEvents > 0 ||
      inspectionsDone > 0 ||
      itemsAdded > 0 ||
      itemsRemoved > 0 ||
      itemsDeleted > 0 ||
      assignmentsDone > 0 ||
      docsStocked > 0 ||
      docsIssued > 0 ||
      feesReceipts > 0;
}
