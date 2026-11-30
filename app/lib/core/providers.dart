import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'config.dart';
import 'models.dart';
import 'realtime.dart';

const _kToken = 'cureq_token';
const _kServer = 'cureq_server_url';
const _kBranch = 'cureq_branch';
const _kDoctor = 'cureq_doctor';

/// Overridden in main() with the loaded SharedPreferences instance.
final prefsProvider = Provider<SharedPreferences>(
  (_) => throw UnimplementedError(),
);

final apiProvider = Provider<ApiClient>((ref) {
  final prefs = ref.watch(prefsProvider);
  final client = ApiClient(
    baseUrl: prefs.getString(_kServer) ?? defaultServerUrl(),
  );
  client.token = prefs.getString(_kToken);
  client.onUnauthorized = () => ref.read(sessionProvider.notifier).expire();
  return client;
});

final realtimeProvider = Provider<RealtimeService>((ref) {
  final svc = RealtimeService(() => ref.read(apiProvider).baseUrl);
  ref.onDispose(svc.dispose);
  return svc;
});

enum AuthStatus { booting, signedOut, signedIn }

class SessionState {
  const SessionState({
    this.status = AuthStatus.booting,
    this.user,
    this.clinic,
    this.doctorProfileId,
    this.message,
  });
  final AuthStatus status;
  final AppUser? user;
  final Clinic? clinic;

  /// Set when the signed-in user is a doctor (their DoctorProfile id).
  final String? doctorProfileId;

  /// One-shot notice for the login screen ("session expired", ...).
  final String? message;
}

/// Auth + the clinic the user manages. Source of truth for "who am I".
class SessionNotifier extends Notifier<SessionState> {
  @override
  SessionState build() {
    final hasToken = ref.read(apiProvider).token != null;
    if (hasToken) {
      Future.microtask(restore);
      return const SessionState(status: AuthStatus.booting);
    }
    return const SessionState(status: AuthStatus.signedOut);
  }

  ApiClient get _api => ref.read(apiProvider);
  SharedPreferences get _prefs => ref.read(prefsProvider);

  Future<void> restore() async {
    try {
      await _loadProfile();
    } on ApiException catch (e) {
      // Offline at launch should not log the user out; a rejected token should.
      if (e.status == 401 || e.status == 403) {
        await _clearToken();
        state = SessionState(status: AuthStatus.signedOut, message: e.message);
      } else {
        state = SessionState(status: AuthStatus.signedOut, message: e.message);
      }
    }
  }

  Future<void> login(String email, String password) async {
    final data = await _api.post(
      '/auth/login',
      body: {'email': email.trim(), 'password': password},
    );
    final user = AppUser.fromJson(
      (data['user'] as Map).cast<String, dynamic>(),
    );
    if (!(user.isAdmin || user.isDoctor)) {
      throw ApiException(
        'This app is for clinic staff. Patients should use the CureQ website.',
      );
    }
    _api.token = data['token'] as String;
    await _prefs.setString(_kToken, _api.token!);
    await _loadProfile();
  }

  Future<void> _loadProfile() async {
    final me = await _api.get('/auth/me');
    final u = (me['user'] as Map).cast<String, dynamic>();
    final user = AppUser.fromJson(u);
    if (!(user.isAdmin || user.isDoctor)) {
      await _clearToken();
      throw ApiException('This app is for clinic staff.');
    }

    String? clinicId;
    String? doctorProfileId;
    final admin = u['clinicAdmin'];
    final doctor = u['doctorProfile'];
    if (admin is Map) clinicId = admin['id']?.toString();
    if (doctor is Map) {
      doctorProfileId = doctor['id']?.toString();
      final schedules = doctor['schedules'];
      if (clinicId == null && schedules is List && schedules.isNotEmpty) {
        clinicId = ((schedules.first as Map)['branch'] as Map?)?['clinicId']
            ?.toString();
      }
    }

    Clinic? clinic;
    if (clinicId != null) {
      final c = await _api.get('/clinics/$clinicId');
      clinic = Clinic.fromJson((c['clinic'] as Map).cast<String, dynamic>());
    }
    state = SessionState(
      status: AuthStatus.signedIn,
      user: user,
      clinic: clinic,
      doctorProfileId: doctorProfileId,
    );
  }

  /// Re-fetch clinic (after adding a doctor, changing seats/plan, ...).
  Future<void> refreshClinic() async {
    final clinic = state.clinic;
    if (clinic == null) return;
    final c = await _api.get('/clinics/${clinic.id}');
    state = SessionState(
      status: state.status,
      user: state.user,
      clinic: Clinic.fromJson((c['clinic'] as Map).cast<String, dynamic>()),
      doctorProfileId: state.doctorProfileId,
    );
  }

  Future<void> logout() async {
    await _clearToken();
    ref.read(realtimeProvider).disconnect();
    state = const SessionState(status: AuthStatus.signedOut);
  }

  void expire() {
    if (state.status != AuthStatus.signedIn) return;
    _clearToken();
    state = const SessionState(
      status: AuthStatus.signedOut,
      message: 'Your session expired. Please sign in again.',
    );
  }

  Future<void> _clearToken() async {
    _api.token = null;
    await _prefs.remove(_kToken);
  }
}

final sessionProvider = NotifierProvider<SessionNotifier, SessionState>(
  SessionNotifier.new,
);

/// Server URL setting (shown on login and in Settings).
class ServerUrlNotifier extends Notifier<String> {
  @override
  String build() => ref.read(apiProvider).baseUrl;

  Future<void> set(String url) async {
    final api = ref.read(apiProvider);
    api.baseUrl = url;
    state = api.baseUrl;
    await ref.read(prefsProvider).setString(_kServer, api.baseUrl);
    ref.read(realtimeProvider).disconnect();
  }
}

final serverUrlProvider = NotifierProvider<ServerUrlNotifier, String>(
  ServerUrlNotifier.new,
);

/// The branch + doctor the user is currently working in (queue, billing...).
class WorkContext {
  const WorkContext({this.branchId, this.doctorId});
  final String? branchId;
  final String? doctorId;
}

class WorkContextNotifier extends Notifier<WorkContext> {
  @override
  WorkContext build() {
    final session = ref.watch(sessionProvider);
    final clinic = session.clinic;
    if (clinic == null || clinic.branches.isEmpty) return const WorkContext();
    final prefs = ref.read(prefsProvider);

    var branch = clinic.branches.firstWhere(
      (b) => b.id == prefs.getString(_kBranch),
      orElse: () => clinic.branches.first,
    );
    // A doctor can only work in a branch where they are scheduled.
    if (session.doctorProfileId != null) {
      final mine = clinic.branches.where(
        (b) => b.doctors.any((d) => d.id == session.doctorProfileId),
      );
      if (mine.isNotEmpty && !mine.contains(branch)) branch = mine.first;
    }
    return WorkContext(
      branchId: branch.id,
      doctorId: _pickDoctor(session, branch, prefs.getString(_kDoctor)),
    );
  }

  String? _pickDoctor(SessionState s, Branch b, String? remembered) {
    if (s.doctorProfileId != null) return s.doctorProfileId;
    if (b.doctors.isEmpty) return null;
    return b.doctors.any((d) => d.id == remembered)
        ? remembered
        : b.doctors.first.id;
  }

  void selectBranch(String id) {
    final session = ref.read(sessionProvider);
    final branch = session.clinic!.branches.firstWhere((b) => b.id == id);
    ref.read(prefsProvider).setString(_kBranch, id);
    state = WorkContext(
      branchId: id,
      doctorId: _pickDoctor(session, branch, state.doctorId),
    );
  }

  void selectDoctor(String id) {
    ref.read(prefsProvider).setString(_kDoctor, id);
    state = WorkContext(branchId: state.branchId, doctorId: id);
  }
}

final workContextProvider = NotifierProvider<WorkContextNotifier, WorkContext>(
  WorkContextNotifier.new,
);

final currentBranchProvider = Provider<Branch?>((ref) {
  final clinic = ref.watch(sessionProvider).clinic;
  final id = ref.watch(workContextProvider).branchId;
  if (clinic == null || id == null) return null;
  for (final b in clinic.branches) {
    if (b.id == id) return b;
  }
  return null;
});
