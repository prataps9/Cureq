import 'dart:async';

import 'package:socket_io_client/socket_io_client.dart' as io;

/// Events pushed by the Node Socket.IO gateway (`queue.socket.ts`).
class RealtimeEvent {
  RealtimeEvent(this.name, this.data);
  final String name;
  final dynamic data;
}

/// One shared socket. Screens call [joinBranch]; events fan out on [events].
/// The server drops room membership on reconnect, so we re-join automatically.
class RealtimeService {
  RealtimeService(this._baseUrl);
  final String Function() _baseUrl;

  io.Socket? _socket;
  String? _branchId;
  final _events = StreamController<RealtimeEvent>.broadcast();
  final _connected = StreamController<bool>.broadcast();
  bool isConnected = false;

  Stream<RealtimeEvent> get events => _events.stream;
  Stream<bool> get connection => _connected.stream;

  static const _watched = [
    'queue:updated',
    'token:called',
    'doctor:break',
    'broadcast:alert',
    'pharmacy:order-updated',
    'lab:order-updated',
  ];

  void joinBranch(String branchId) {
    if (_branchId != null && _branchId != branchId) {
      _socket?.emit('leave:branch', _branchId);
    }
    _branchId = branchId;
    final s = _socket ??= _create();
    if (s.connected) {
      s.emit('join:branch', branchId);
    }
  }

  io.Socket _create() {
    final s = io.io(
      _baseUrl(),
      io.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .enableReconnection()
          .setReconnectionAttempts(1 << 30)
          .setReconnectionDelay(1000)
          .setReconnectionDelayMax(8000)
          .build(),
    );
    s.onConnect((_) {
      isConnected = true;
      _connected.add(true);
      if (_branchId != null) s.emit('join:branch', _branchId);
    });
    s.onDisconnect((_) {
      isConnected = false;
      _connected.add(false);
    });
    s.onConnectError((_) {
      isConnected = false;
      _connected.add(false);
    });
    for (final name in _watched) {
      s.on(name, (data) => _events.add(RealtimeEvent(name, data)));
    }
    return s;
  }

  void disconnect() {
    _socket?.dispose();
    _socket = null;
    _branchId = null;
    isConnected = false;
    _connected.add(false);
  }

  void dispose() {
    disconnect();
    _events.close();
    _connected.close();
  }
}
