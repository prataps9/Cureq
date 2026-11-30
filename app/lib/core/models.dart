// Plain data classes mirroring the Prisma models returned by the Node API.

T? _d<T>(dynamic v) => v is T ? v : null;
String _s(dynamic v, [String fallback = '']) =>
    v == null ? fallback : v.toString();
int _i(dynamic v, [int fallback = 0]) =>
    v is num ? v.toInt() : int.tryParse(_s(v)) ?? fallback;
double _f(dynamic v, [double fallback = 0]) =>
    v is num ? v.toDouble() : double.tryParse(_s(v)) ?? fallback;
List<Map<String, dynamic>> _list(dynamic v) => v is List
    ? v.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList()
    : <Map<String, dynamic>>[];

class AppUser {
  AppUser({
    required this.id,
    required this.name,
    required this.role,
    this.email,
    this.phone,
  });
  final String id;
  final String name;
  final String role;
  final String? email;
  final String? phone;

  bool get isAdmin => role == 'CLINIC_ADMIN' || role == 'SUPER_ADMIN';
  bool get isDoctor => role == 'DOCTOR';

  factory AppUser.fromJson(Map<String, dynamic> j) => AppUser(
    id: _s(j['id']),
    name: _s(j['name']),
    role: _s(j['role'], 'PATIENT'),
    email: _d<String>(j['email']),
    phone: _d<String>(j['phone']),
  );
}

class Doctor {
  Doctor({
    required this.id,
    required this.name,
    required this.speciality,
    this.phone,
    this.email,
  });
  final String id; // DoctorProfile.id (used by the queue API)
  final String name;
  final String speciality;
  final String? phone;
  final String? email;

  factory Doctor.fromJson(Map<String, dynamic> j) {
    final user = (j['user'] as Map?)?.cast<String, dynamic>() ?? const {};
    return Doctor(
      id: _s(j['id']),
      name: _s(user['name'], 'Doctor'),
      speciality: _s(j['speciality']),
      phone: _d<String>(user['phone']),
      email: _d<String>(user['email']),
    );
  }
}

class Branch {
  Branch({
    required this.id,
    required this.name,
    required this.address,
    required this.phone,
    required this.waitingSeats,
    required this.doctors,
  });
  final String id;
  final String name;
  final String address;
  final String phone;
  final int waitingSeats;
  final List<Doctor> doctors;

  factory Branch.fromJson(Map<String, dynamic> j) {
    final seen = <String>{};
    final docs = <Doctor>[];
    for (final s in _list(j['schedules'])) {
      final d = (s['doctor'] as Map?)?.cast<String, dynamic>();
      if (d == null) continue;
      final doc = Doctor.fromJson(d);
      if (seen.add(doc.id)) docs.add(doc);
    }
    return Branch(
      id: _s(j['id']),
      name: _s(j['name']),
      address: _s(j['address']),
      phone: _s(j['phone']),
      waitingSeats: _i(j['waitingSeats'], 10),
      doctors: docs,
    );
  }
}

class Clinic {
  Clinic({
    required this.id,
    required this.name,
    required this.speciality,
    required this.plan,
    required this.branches,
  });
  final String id;
  final String name;
  final String speciality;
  final String plan;
  final List<Branch> branches;

  /// Every distinct doctor across all branches.
  List<Doctor> get allDoctors {
    final seen = <String>{};
    return [
      for (final b in branches)
        for (final d in b.doctors)
          if (seen.add(d.id)) d,
    ];
  }

  factory Clinic.fromJson(Map<String, dynamic> j) => Clinic(
    id: _s(j['id']),
    name: _s(j['name']),
    speciality: _s(j['speciality']),
    plan: _s(j['plan'], 'FREE'),
    branches: _list(j['branches']).map(Branch.fromJson).toList(),
  );
}

class QueueToken {
  QueueToken({
    required this.id,
    required this.tokenNo,
    required this.patientName,
    required this.patientPhone,
    required this.type,
    required this.visitType,
    required this.status,
    required this.estimatedWait,
    required this.seatStatus,
    this.chiefComplaint,
    this.notes,
    this.checkInTime,
    this.fee,
  });
  final String id;
  final String tokenNo;
  final String patientName;
  final String patientPhone;
  final String type; // GENERAL | PRIORITY | EMERGENCY
  final String visitType; // NEW | FOLLOW_UP | EMERGENCY
  final String status; // WAITING | IN_CONSULTATION | SERVED | SKIPPED | NO_SHOW
  final int estimatedWait;
  final String seatStatus; // SEATED | WAITING_OUTSIDE
  final String? chiefComplaint;
  final String? notes;
  final DateTime? checkInTime;
  final double? fee;

  bool get inConsultation => status == 'IN_CONSULTATION';

  factory QueueToken.fromJson(Map<String, dynamic> j) => QueueToken(
    id: _s(j['id']),
    tokenNo: _s(j['tokenNo']),
    patientName: _s(j['patientName']),
    patientPhone: _s(j['patientPhone']),
    type: _s(j['type'], 'GENERAL'),
    visitType: _s(j['visitType'], 'NEW'),
    status: _s(j['status'], 'WAITING'),
    estimatedWait: _i(j['estimatedWait']),
    seatStatus: _s(j['seatStatus'], 'SEATED'),
    chiefComplaint: _d<String>(j['chiefComplaint']),
    notes: _d<String>(j['notes']),
    checkInTime: DateTime.tryParse(_s(j['checkInTime']))?.toLocal(),
    fee: j['consultationFee'] == null ? null : _f(j['consultationFee']),
  );
}

class LiveQueue {
  const LiveQueue({
    this.active = const [],
    this.served = const [],
    this.skipped = const [],
    this.noShow = const [],
  });
  final List<QueueToken> active;
  final List<QueueToken> served;
  final List<QueueToken> skipped;
  final List<QueueToken> noShow;

  LiveQueue copyWith({List<QueueToken>? active}) => LiveQueue(
    active: active ?? this.active,
    served: served,
    skipped: skipped,
    noShow: noShow,
  );

  factory LiveQueue.fromJson(Map<String, dynamic> j) {
    List<QueueToken> t(String k) =>
        _list(j[k]).map(QueueToken.fromJson).toList();
    return LiveQueue(
      active: t('active'),
      served: t('served'),
      skipped: t('skipped'),
      noShow: t('noshow'),
    );
  }
}

class Appointment {
  Appointment({
    required this.id,
    required this.date,
    required this.timeSlot,
    required this.status,
    required this.type,
    required this.patientName,
    required this.patientPhone,
    required this.doctorName,
  });
  final String id;
  final String date;
  final String timeSlot;
  final String status; // BOOKED | CHECKED_IN | CANCELLED
  final String type;
  final String patientName;
  final String patientPhone;
  final String doctorName;

  factory Appointment.fromJson(Map<String, dynamic> j) {
    final p = (j['patient'] as Map?)?.cast<String, dynamic>() ?? const {};
    final d = (j['doctor'] as Map?)?.cast<String, dynamic>() ?? const {};
    final du = (d['user'] as Map?)?.cast<String, dynamic>() ?? const {};
    return Appointment(
      id: _s(j['id']),
      date: _s(j['date']),
      timeSlot: _s(j['timeSlot']),
      status: _s(j['status'], 'BOOKED'),
      type: _s(j['type'], 'NEW'),
      patientName: _s(p['name'], 'Patient'),
      patientPhone: _s(p['phone']),
      doctorName: _s(du['name'], 'Doctor'),
    );
  }
}

class Patient {
  Patient({
    required this.id,
    required this.name,
    this.phone,
    this.age,
    this.gender,
    this.bloodGroup,
  });
  final String id;
  final String name;
  final String? phone;
  final int? age;
  final String? gender;
  final String? bloodGroup;

  factory Patient.fromJson(Map<String, dynamic> j) => Patient(
    id: _s(j['id']),
    name: _s(j['name']),
    phone: _d<String>(j['phone']),
    age: j['age'] == null ? null : _i(j['age']),
    gender: _d<String>(j['gender']),
    bloodGroup: _d<String>(j['bloodGroup']),
  );
}

class VisitLog {
  VisitLog({
    required this.date,
    required this.tokenNo,
    required this.doctorName,
    required this.specialty,
    this.chiefComplaint,
    this.notes,
    this.followUpDate,
  });
  final DateTime? date;
  final String tokenNo;
  final String doctorName;
  final String specialty;
  final String? chiefComplaint;
  final String? notes;
  final String? followUpDate;

  factory VisitLog.fromJson(Map<String, dynamic> j) => VisitLog(
    date: DateTime.tryParse(_s(j['date']))?.toLocal(),
    tokenNo: _s(j['tokenNo']),
    doctorName: _s(j['doctorName']),
    specialty: _s(j['specialty']),
    chiefComplaint: _d<String>(j['chiefComplaint']),
    notes: _d<String>(j['notes']),
    followUpDate: _d<String>(j['followUpDate']),
  );
}

class InvoiceLine {
  InvoiceLine({
    required this.description,
    required this.qty,
    required this.unitPrice,
  });
  final String description;
  final int qty;
  final double unitPrice;
  double get total => qty * unitPrice;

  Map<String, dynamic> toJson() => {
    'description': description,
    'qty': qty,
    'unitPrice': unitPrice,
    'total': total,
  };
}

class Invoice {
  Invoice({
    required this.id,
    required this.invoiceNo,
    required this.patientName,
    required this.patientPhone,
    required this.doctorName,
    required this.items,
    required this.subtotal,
    required this.discount,
    required this.tax,
    required this.total,
    required this.status,
    this.paymentMethod,
    this.createdAt,
  });
  final String id;
  final String invoiceNo;
  final String patientName;
  final String patientPhone;
  final String doctorName;
  final List<InvoiceLine> items;
  final double subtotal;
  final double discount;
  final double tax;
  final double total;
  final String status; // PENDING | PAID | CANCELLED
  final String? paymentMethod;
  final DateTime? createdAt;

  factory Invoice.fromJson(Map<String, dynamic> j) => Invoice(
    id: _s(j['id']),
    invoiceNo: _s(j['invoiceNo']),
    patientName: _s(j['patientName']),
    patientPhone: _s(j['patientPhone']),
    doctorName: _s(j['doctorName']),
    items: _list(j['items'])
        .map(
          (e) => InvoiceLine(
            description: _s(e['description']),
            qty: _i(e['qty'], 1),
            unitPrice: _f(e['unitPrice']),
          ),
        )
        .toList(),
    subtotal: _f(j['subtotal']),
    discount: _f(j['discount']),
    tax: _f(j['tax']),
    total: _f(j['total']),
    status: _s(j['status'], 'PENDING'),
    paymentMethod: _d<String>(j['paymentMethod']),
    createdAt: DateTime.tryParse(_s(j['createdAt']))?.toLocal(),
  );
}

/// Pharmacy or lab order (the two share most fields).
class ClinicOrder {
  ClinicOrder({
    required this.id,
    required this.patientName,
    required this.patientPhone,
    required this.status,
    required this.lines,
    this.tokenNo,
    this.doctorName,
    this.specialNotes,
    this.urgent = false,
    this.createdAt,
  });
  final String id;
  final String patientName;
  final String patientPhone;
  final String status;
  final List<String> lines;
  final String? tokenNo;
  final String? doctorName;
  final String? specialNotes;
  final bool urgent;
  final DateTime? createdAt;

  factory ClinicOrder.fromJson(Map<String, dynamic> j, {required bool lab}) {
    final raw = _list(lab ? j['tests'] : j['items']);
    final lines = raw.map((e) {
      if (lab) {
        final ins = _s(e['instructions']);
        return ins.isEmpty ? _s(e['testName']) : '${_s(e['testName'])} — $ins';
      }
      final parts = [
        _s(e['dosage']),
        _s(e['frequency']),
        _s(e['duration']),
      ].where((p) => p.isNotEmpty).join(' · ');
      return parts.isEmpty ? _s(e['name']) : '${_s(e['name'])} — $parts';
    }).toList();
    return ClinicOrder(
      id: _s(j['id']),
      patientName: _s(j['patientName']),
      patientPhone: _s(j['patientPhone']),
      status: _s(j['status'], 'PENDING'),
      lines: lines,
      tokenNo: _d<String>(j['tokenNo']),
      doctorName: _d<String>((j['prescription'] as Map?)?['doctorName']),
      specialNotes: _d<String>(j['specialNotes']),
      urgent: _s(j['priority']) == 'URGENT',
      createdAt: DateTime.tryParse(_s(j['createdAt']))?.toLocal(),
    );
  }
}

class WaitlistEntry {
  WaitlistEntry({
    required this.id,
    required this.patientName,
    required this.patientPhone,
    required this.doctorName,
    required this.targetDate,
    this.chiefComplaint,
  });
  final String id;
  final String patientName;
  final String patientPhone;
  final String doctorName;
  final String targetDate;
  final String? chiefComplaint;

  factory WaitlistEntry.fromJson(Map<String, dynamic> j) {
    final du =
        ((j['doctor'] as Map?)?['user'] as Map?)?.cast<String, dynamic>() ??
        const {};
    return WaitlistEntry(
      id: _s(j['id']),
      patientName: _s(j['patientName']),
      patientPhone: _s(j['patientPhone']),
      doctorName: _s(du['name'], 'Doctor'),
      targetDate: _s(j['targetDate']),
      chiefComplaint: _d<String>(j['chiefComplaint']),
    );
  }
}

class Analytics {
  Analytics({
    required this.registered,
    required this.inQueue,
    required this.served,
    required this.noShow,
    required this.volume,
    required this.waitTrend,
    required this.doctors,
  });
  final int registered, inQueue, served, noShow;
  final List<({String label, double value})> volume;
  final List<({String label, double value})> waitTrend;
  final List<
    ({
      String name,
      String speciality,
      int served,
      int noShowRate,
      int avgMinutes,
    })
  >
  doctors;

  factory Analytics.fromJson(Map<String, dynamic> j) {
    final s = (j['stats'] as Map?)?.cast<String, dynamic>() ?? const {};
    List<({String label, double value})> series(dynamic raw, String valueKey) =>
        _list(raw)
            .map((e) => (label: _s(e['day']), value: _f(e[valueKey])))
            .toList();
    return Analytics(
      registered: _i(s['registered']),
      inQueue: _i(s['inQueue']),
      served: _i(s['served']),
      noShow: _i(s['noshow']),
      volume: series(j['volumeData'], 'count'),
      waitTrend: series(j['waitTimeData'], 'waitMinutes'),
      doctors: _list(j['doctorPerformance'])
          .map(
            (e) => (
              name: _s(e['name'], 'Doctor'),
              speciality: _s(e['speciality']),
              served: _i(e['servedCount']),
              noShowRate: _i(e['noShowRate']),
              avgMinutes: _i(e['avgConsultationTime']),
            ),
          )
          .toList(),
    );
  }
}

class Revenue {
  Revenue({
    required this.today,
    required this.week,
    required this.month,
    required this.daily,
  });
  final double today, week, month;
  final List<({String label, double value})> daily;

  factory Revenue.fromJson(Map<String, dynamic> j) => Revenue(
    today: _f(j['todayRevenue']),
    week: _f(j['weekRevenue']),
    month: _f(j['monthRevenue']),
    daily: _list(j['dailyRevenue'])
        .map((e) => (label: _s(e['day']), value: _f(e['revenue'])))
        .toList(),
  );
}

class TodayAppointments {
  TodayAppointments({
    required this.total,
    required this.checkedIn,
    required this.pending,
    required this.cancelled,
    required this.upcoming,
  });
  final int total, checkedIn, pending, cancelled;
  final List<({String time, String patient, String doctor})> upcoming;

  factory TodayAppointments.fromJson(Map<String, dynamic> j) =>
      TodayAppointments(
        total: _i(j['total']),
        checkedIn: _i(j['checkedIn']),
        pending: _i(j['pending']),
        cancelled: _i(j['cancelled']),
        upcoming: _list(j['upcoming'])
            .map(
              (e) => (
                time: _s(e['timeSlot']),
                patient: _s(e['patientName']),
                doctor: _s(e['doctorName']),
              ),
            )
            .toList(),
      );
}

List<Map<String, dynamic>> asMapList(dynamic v) => _list(v);
