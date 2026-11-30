enum MilkDeliveryFrequency { daily, alternateDays, selectedDays, randomDays }

enum MilkSubscriptionStatus { active, paused, cancelled }

/// Delivery shifts, in delivery order. Early morning milk is the
/// evening before's milk, kept cold overnight; changes to it close
/// at 9 PM the evening before (the server fixes the list then).
enum MilkDeliveryShift {
  earlyMorning,
  morning,
  evening;

  /// The server's name: early_morning, morning, evening.
  String get apiName => this == earlyMorning ? 'early_morning' : name;

  static MilkDeliveryShift fromApi(String value) =>
      value == 'early_morning' ? earlyMorning : values.byName(value);
}

/// Route-based shift availability configuration.
///
/// Each delivery route/area can have shifts enabled or disabled.
/// The owner configures which shifts are available for which routes.
class RouteShiftAvailability {
  /// The route/area identifier (e.g., area ID, pin code prefix, zone code)
  final String routeId;

  /// Which shifts are enabled for this route.
  /// If a shift is not in this list, it is considered "off" for this route.
  final Set<MilkDeliveryShift> enabledShifts;

  /// Optional route name for display.
  final String? routeName;

  RouteShiftAvailability({
    required this.routeId,
    Set<MilkDeliveryShift>? enabledShifts,
    this.routeName,
  }) : enabledShifts = enabledShifts ?? {
      MilkDeliveryShift.earlyMorning,
      MilkDeliveryShift.morning,
      MilkDeliveryShift.evening,
    };

  /// Whether a specific shift is enabled for this route.
  bool isShiftEnabled(MilkDeliveryShift shift) =>
      enabledShifts.contains(shift);

  RouteShiftAvailability copyWith({
    String? routeId,
    Set<MilkDeliveryShift>? enabledShifts,
    String? routeName,
  }) =>
      RouteShiftAvailability(
        routeId: routeId ?? this.routeId,
        enabledShifts: enabledShifts ?? this.enabledShifts,
        routeName: routeName ?? this.routeName,
      );

  /// Creates a RouteShiftAvailability from JSON.
  factory RouteShiftAvailability.fromJson(Map<String, dynamic> json) {
    final shiftsList = json['enabled_shifts'] as List?;
    final enabledShifts = <MilkDeliveryShift>{};
    if (shiftsList != null) {
      for (final s in shiftsList) {
        try {
          enabledShifts.add(MilkDeliveryShift.fromApi(s as String));
        } catch (_) {
          // Ignore invalid shift names
        }
      }
    }
    // If no shifts parsed, default to all enabled
    if (enabledShifts.isEmpty) {
      enabledShifts.addAll({
        MilkDeliveryShift.earlyMorning,
        MilkDeliveryShift.morning,
        MilkDeliveryShift.evening,
      });
    }
    return RouteShiftAvailability(
      routeId: json['route_id'] as String? ?? json['routeId'] as String? ?? '',
      enabledShifts: enabledShifts,
      routeName: json['route_name'] as String? ?? json['routeName'] as String?,
    );
  }

  /// Converts this to JSON for the API.
  Map<String, Object?> toJson() => {
    'route_id': routeId,
    'route_name': routeName,
    'enabled_shifts': [for (final s in enabledShifts) s.apiName],
  };
}

/// Each shift has its own quantity and delivery schedule.
class MilkShiftSchedule {
  final MilkDeliveryShift shift;

  // Quantity stored in millilitres.
  // Examples: 500 = 0.5 L, 1000 = 1 L.
  final int quantityMl;

  final MilkDeliveryFrequency frequency;

  // Monday = 1, Sunday = 7.
  final List<int> selectedWeekdays;

  // Individual delivery dates for Random Days.
  final List<DateTime> selectedRandomDates;

  final DateTime startDate;
  final DateTime? endDate;

  /// The route/area this schedule belongs to.
  final String? routeId;

  MilkShiftSchedule({
    required this.shift,
    required this.quantityMl,
    required this.frequency,
    this.selectedWeekdays = const [],
    this.selectedRandomDates = const [],
    required this.startDate,
    this.endDate,
    this.routeId,
  });

  MilkShiftSchedule copyWith({
    MilkDeliveryShift? shift,
    int? quantityMl,
    MilkDeliveryFrequency? frequency,
    List<int>? selectedWeekdays,
    List<DateTime>? selectedRandomDates,
    DateTime? startDate,
    DateTime? endDate,
    String? routeId,
    bool clearEndDate = false,
  }) {
    return MilkShiftSchedule(
      shift: shift ?? this.shift,
      quantityMl: quantityMl ?? this.quantityMl,
      frequency: frequency ?? this.frequency,
      selectedWeekdays: selectedWeekdays ?? this.selectedWeekdays,
      selectedRandomDates: selectedRandomDates ?? this.selectedRandomDates,
      startDate: startDate ?? this.startDate,
      endDate: clearEndDate ? null : (endDate ?? this.endDate),
      routeId: routeId ?? this.routeId,
    );
  }
}

class MilkSubscription {
  final String id;
  final String productId;

  // NEW: Independent delivery schedules with route awareness.
  // A subscription may contain any of Early morning, Morning, Evening.
  // Each schedule may have a routeId specifying which route/area it serves.
  final List<MilkShiftSchedule> shiftSchedules;

  // LEGACY FIELDS:
  // Retained temporarily for compatibility with existing
  // setup screens, saved cards, and subscription manager.
  // These will be migrated in later steps.
  final int quantity;
  final MilkDeliveryFrequency frequency;
  final List<int> selectedWeekdays;
  final List<DateTime> selectedRandomDates;
  final DateTime startDate;
  final DateTime? endDate;

  final MilkSubscriptionStatus status;

  /// When the plan was cancelled; null while open (or unknown for
  /// plans cancelled before the phone kept it).
  final DateTime? cancelledAt;

  /// Vacation: a paused plan delivers again from this date (the
  /// server restarts it). Null: paused until the customer resumes.
  final DateTime? resumeOn;

  /// Vacation days (owner decision 2026-11-11): no milk on these
  /// days (date only, sorted); the plan stays active. Any number of
  /// separate days or ranges.
  final List<DateTime> vacationDates;

  /// The server's approval: 'pending' (a new plan waiting for
  /// Sudhamrtam: no milk yet), 'approved' or 'rejected' (cancelled,
  /// with [rejectReason]). Null for plans kept only on the phone.
  final String? approval;
  final String? rejectReason;

  /// Sudhamrtam's note when approving (owner request 2026-11-26), e.g.
  /// why milk starts later than asked.
  final String? approvalNote;

  MilkSubscription({
    required this.id,
    required this.productId,
    this.shiftSchedules = const [],
    required this.quantity,
    required this.frequency,
    this.selectedWeekdays = const [],
    this.selectedRandomDates = const [],
    required this.startDate,
    this.endDate,
    this.status = MilkSubscriptionStatus.active,
    this.cancelledAt,
    this.resumeOn,
    this.vacationDates = const [],
    this.approval,
    this.rejectReason,
    this.approvalNote,
  });

  /// Retrieve a schedule for a specific shift.
  MilkShiftSchedule? scheduleFor(MilkDeliveryShift shift) {
    for (final schedule in shiftSchedules) {
      if (schedule.shift == shift) {
        return schedule;
      }
    }
    return null;
  }

  bool get hasMorningDelivery => scheduleFor(MilkDeliveryShift.morning) != null;

  bool get hasEveningDelivery => scheduleFor(MilkDeliveryShift.evening) != null;

  /// Whether this plan was rejected by the server.
  bool get isRejected => approval == 'rejected';

  /// Whether this plan is waiting for Sudhamrtam's approval.
  /// New plans have approval == 'pending'; they deliver no milk until approved.
  bool get isWaitingForApproval => approval == 'pending';

  /// Whether [date] is a vacation day for this plan.
  bool isVacationDay(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    for (final d in vacationDates) {
      final v = DateTime(d.year, d.month, d.day);
      if (v == day) return true;
    }
    return false;
  }

  /// Whether this plan is on vacation on [date] (either paused with a
  /// return date, or has [date] as a vacation day while active).
  bool isOnVacation(DateTime date) {
    if (status == MilkSubscriptionStatus.paused && resumeOn != null) {
      return date.isBefore(resumeOn!);
    }
    return status == MilkSubscriptionStatus.active && isVacationDay(date);
  }

  /// The approval note to show on [date], or null.
  /// Shown for approved plans, from the start date until a week after.
  String? approvalNoteOn(DateTime date) {
    if (approval != 'approved' || approvalNote == null) return null;
    final day = DateTime(date.year, date.month, date.day);
    final start = DateTime(startDate.year, startDate.month, startDate.day);
    final end = start.add(const Duration(days: 7));
    if (day.isBefore(start) || day.isAfter(end)) return null;
    return approvalNote;
  }

  /// Vacation days from [today] on.
  List<DateTime> vacationDaysFrom(DateTime today) {
    final from = DateTime(today.year, today.month, today.day);
    return [
      for (final d in vacationDates)
        if (!d.isBefore(from)) d,
    ];
  }

  // Sum of configured quantities.
  // This is not necessarily the quantity delivered each day,
  // because Morning and Evening may follow different schedules.
  int get combinedQuantityMl {
    var total = 0;

    for (final schedule in shiftSchedules) {
      total += schedule.quantityMl;
    }

    return total;
  }

  MilkSubscription copyWith({
    String? id,
    String? productId,
    List<MilkShiftSchedule>? shiftSchedules,
    int? quantity,
    MilkDeliveryFrequency? frequency,
    List<int>? selectedWeekdays,
    List<DateTime>? selectedRandomDates,
    DateTime? startDate,
    DateTime? endDate,
    MilkSubscriptionStatus? status,
    DateTime? cancelledAt,
    DateTime? resumeOn,
    bool clearResumeOn = false,
    List<DateTime>? vacationDates,
    String? approval,
    String? rejectReason,
    String? approvalNote,
  }) {
    return MilkSubscription(
      id: id ?? this.id,
      productId: productId ?? this.productId,
      shiftSchedules: shiftSchedules ?? this.shiftSchedules,
      quantity: quantity ?? this.quantity,
      frequency: frequency ?? this.frequency,
      selectedWeekdays: selectedWeekdays ?? this.selectedWeekdays,
      selectedRandomDates: selectedRandomDates ?? this.selectedRandomDates,
      startDate: startDate ?? this.startDate,
      endDate: clearResumeOn ? null : (endDate ?? this.endDate),
      status: status ?? this.status,
      cancelledAt: cancelledAt ?? this.cancelledAt,
      resumeOn: clearResumeOn ? null : (resumeOn ?? this.resumeOn),
      vacationDates: vacationDates ?? this.vacationDates,
      approval: approval ?? this.approval,
      rejectReason: rejectReason ?? this.rejectReason,
      approvalNote: approvalNote ?? this.approvalNote,
    );
  }
}