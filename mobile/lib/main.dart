import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_mbtiles/flutter_map_mbtiles.dart';
import 'package:latlong2/latlong.dart';
import 'package:nearby_connections/nearby_connections.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

void main() {
  runApp(const LynqApp());
}

const String lynqServiceId = 'com.zynex.lynq';

class LynqApp extends StatelessWidget {
  const LynqApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'LYNQ',
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF4F7FB),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1769AA),
          brightness: Brightness.light,
        ),
        textTheme: const TextTheme(
          headlineSmall: TextStyle(
            color: Color(0xFF142B45),
            fontSize: 24,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.6,
          ),
          titleLarge: TextStyle(
            color: Color(0xFF142B45),
            fontSize: 20,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.35,
          ),
          titleMedium: TextStyle(
            color: Color(0xFF142B45),
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
          bodyMedium: TextStyle(
            color: Color(0xFF536579),
            fontSize: 14,
            height: 1.4,
          ),
        ),
      ),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final Nearby nearby = Nearby();

  final String deviceName = 'LYNQ-${Random().nextInt(9000) + 1000}';

  String selectedCategory = 'Medical';

  Position? currentPosition;
  bool isLoadingLocation = false;
  String? locationError;

  final MapController _mapController = MapController();

  LatLng? selectedSOSLocation;
  String? selectedSOSSender;

  // Offline map variables
  MbTilesTileProvider? _offlineTileProvider;
  bool isOfflineMapLoaded = false;
  String? offlineMapName;
  bool isLoadingOfflineMap = false;

  bool isAdvertising = false;
  bool isDiscovering = false;
  bool isStartingNearby = false;

  String connectionStatus = 'Not connected';

  final Map<String, String> discoveredDevices = {};
  final Set<String> connectedDevices = {};
  final Set<String> connectionAttempts = {};

  // Automatically retry connections to discovered devices after signal loss.
  Timer? _reconnectTimer;
  final Map<String, DateTime> _lastConnectionAttempt = {};
  static const Duration _reconnectCheckInterval = Duration(seconds: 5);
  static const Duration _reconnectCooldown = Duration(seconds: 8);

  final List<Map<String, dynamic>> receivedMessages = [];

  // Tracks SOS messages and acknowledgements already processed by this device.
  final Set<String> processedMessageIds = {};
  final Set<String> processedAcknowledgementIds = {};

  // For each SOS, remember the device it arrived from. This lets an
  // acceptance acknowledgement travel back along the same route.
  final Map<String, String> previousHopByMessageId = {};

  // Prevent duplicate response dialogs for the same SOS.
  final Set<String> activeSOSDialogs = {};

  // Maximum number of forwarding hops for an SOS message.
  static const int maxHops = 5;

  final List<Map<String, dynamic>> categories = [
    {'name': 'Medical', 'icon': Icons.medical_services_outlined},
    {'name': 'Rescue', 'icon': Icons.health_and_safety_outlined},
    {'name': 'Food & Water', 'icon': Icons.water_drop_outlined},
    {'name': 'Shelter', 'icon': Icons.home_outlined},
  ];

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      startNearby();
      restoreOfflineMap();
    });
  }

  // Restore a previously loaded offline map after app restart.
  Future<void> restoreOfflineMap() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final mapFile = File('${directory.path}/lynq_city.mbtiles');

      if (!await mapFile.exists()) return;

      final provider = MbTilesTileProvider.fromPath(path: mapFile.path);

      if (!mounted) {
        provider.dispose();
        return;
      }

      setState(() {
        _offlineTileProvider = provider;
        isOfflineMapLoaded = true;
        offlineMapName = 'lynq_city.mbtiles';
      });
    } catch (e) {
      debugPrint('Could not restore offline map: $e');
    }
  }

  // Select and copy an MBTiles file into app storage.
  Future<void> loadOfflineMap() async {
    if (isLoadingOfflineMap) return;

    setState(() {
      isLoadingOfflineMap = true;
    });

    try {
      // Open the file picker.
      final selectedFile = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['mbtiles'],
      );

      // User cancelled file selection.
      if (selectedFile == null) return;

      final directory = await getApplicationDocumentsDirectory();

      final destinationPath = '${directory.path}/lynq_city.mbtiles';

      final destinationFile = File(destinationPath);

      // Copy the selected MBTiles file into app storage.
      final sink = destinationFile.openWrite();

      await sink.addStream(selectedFile.readAsByteStream());

      await sink.close();

      // Open the offline map database.
      final newProvider = MbTilesTileProvider.fromPath(path: destinationPath);

      if (!mounted) {
        newProvider.dispose();
        return;
      }

      final oldProvider = _offlineTileProvider;

      setState(() {
        _offlineTileProvider = newProvider;
        isOfflineMapLoaded = true;
        offlineMapName = selectedFile.name;
      });

      oldProvider?.dispose();

      _showMessage('Offline map loaded successfully.');
    } catch (e) {
      _showMessage('Could not load offline map: $e');
    } finally {
      if (mounted) {
        setState(() {
          isLoadingOfflineMap = false;
        });
      }
    }
  }

  // Request permissions required for nearby communication.
  Future<bool> requestNearbyPermissions() async {
    try {
      LocationPermission locationPermission =
          await Geolocator.checkPermission();

      if (locationPermission == LocationPermission.denied) {
        locationPermission = await Geolocator.requestPermission();
      }

      if (locationPermission == LocationPermission.denied ||
          locationPermission == LocationPermission.deniedForever) {
        _showMessage('Location permission is required.');
        return false;
      }

      final bluetoothResults = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.bluetoothAdvertise,
      ].request();

      final bluetoothGranted = bluetoothResults.values.every(
        (permission) => permission.isGranted,
      );

      if (!bluetoothGranted) {
        _showMessage(
          'Please grant Bluetooth Scan, Connect and Advertise permissions.',
        );
        return false;
      }

      final nearbyWifi = await Permission.nearbyWifiDevices.request();

      if (!nearbyWifi.isGranted) {
        _showMessage('Please grant Nearby Devices permission.');
        return false;
      }

      return true;
    } catch (e) {
      _showMessage('Permission error: $e');
      return false;
    }
  }

  // Check whether Bluetooth and Location services are switched on.
  // If either service is off, keep showing the prompt until the user retries
  // after enabling it or chooses to cancel.
  Future<bool> _ensureRequiredServicesEnabled() async {
    while (mounted) {
      final bluetoothEnabled =
          await Permission.bluetooth.serviceStatus.isEnabled;
      final locationEnabled = await Geolocator.isLocationServiceEnabled();

      if (!mounted) return false;

      if (bluetoothEnabled && locationEnabled) {
        return true;
      }

      final missingServices = <String>[
        if (!bluetoothEnabled) 'Bluetooth',
        if (!locationEnabled) 'Location / GPS',
      ];

      final shouldRetry = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) {
          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: const Row(
              children: [
                Icon(Icons.settings_rounded, color: Color(0xFF1769AA)),
                SizedBox(width: 10),
                Expanded(child: Text('Enable Required Services')),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'LYNQ needs Bluetooth and Location/GPS to discover nearby '
                  'devices and share emergency locations.',
                ),
                const SizedBox(height: 14),
                const Text(
                  'Please turn on the following service(s):',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                ...missingServices.map(
                  (service) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.error_outline,
                          color: Colors.red,
                          size: 19,
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(service)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'You can enable them from your phone settings or Quick '
                  'Settings, then tap Retry.',
                  style: TextStyle(fontSize: 12, color: Colors.blueGrey),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1769AA),
                  foregroundColor: Colors.white,
                ),
                child: const Text('Retry'),
              ),
            ],
          );
        },
      );

      if (shouldRetry != true) {
        return false;
      }
    }

    return false;
  }

  // Start advertising and discovering nearby LYNQ phones.
  Future<void> startNearby() async {
    if (isAdvertising || isDiscovering || isStartingNearby) return;

    isStartingNearby = true;

    try {
      final permissionsGranted = await requestNearbyPermissions();

      if (!permissionsGranted || !mounted) return;

      final servicesEnabled = await _ensureRequiredServicesEnabled();

      if (!servicesEnabled || !mounted) return;

      await getCurrentLocation();

      if (!mounted) return;

      final advertisingStarted = await nearby.startAdvertising(
        deviceName,
        Strategy.P2P_CLUSTER,
        onConnectionInitiated: (id, info) {
          handleConnectionRequest(id, info);
        },
        onConnectionResult: (id, status) {
          handleConnectionResult(id, status);
        },
        onDisconnected: (id) {
          handleDisconnection(id);
        },
        serviceId: lynqServiceId,
      );

      final discoveryStarted = await nearby.startDiscovery(
        deviceName,
        Strategy.P2P_CLUSTER,
        onEndpointFound: (id, name, serviceId) {
          if (!mounted) return;

          if (serviceId == lynqServiceId) {
            setState(() {
              discoveredDevices[id] = name;
            });

            _tryReconnectToDevice(id, name);
          }
        },
        onEndpointLost: (id) {
          if (!mounted) return;

          setState(() {
            discoveredDevices.remove(id);
          });
          connectionAttempts.remove(id);
          _lastConnectionAttempt.remove(id);
        },
        serviceId: lynqServiceId,
      );

      if (!mounted) return;

      setState(() {
        isAdvertising = advertisingStarted;
        isDiscovering = discoveryStarted;
        connectionStatus = 'Searching for nearby LYNQ devices';
      });

      _startReconnectMonitor();

      _showMessage('Nearby mode started. Looking for other LYNQ phones.');
    } catch (e) {
      _showMessage('Could not start nearby mode: $e');
    } finally {
      isStartingNearby = false;
    }
  }

  // Periodically retry discovered devices in case they return to range.
  void _startReconnectMonitor() {
    _reconnectTimer ??= Timer.periodic(_reconnectCheckInterval, (_) {
      if (!mounted || (!isAdvertising && !isDiscovering)) return;

      for (final entry in discoveredDevices.entries.toList()) {
        _tryReconnectToDevice(entry.key, entry.value);
      }
    });
  }

  // Only the phone selected by the device-name rule initiates the connection.
  void _tryReconnectToDevice(String endpointId, String endpointName) {
    if (!endpointName.startsWith('LYNQ-')) return;

    // Keep one initiator per pair to reduce simultaneous connection requests.
    if (deviceName.compareTo(endpointName) >= 0) return;

    if (connectedDevices.contains(endpointId) ||
        connectionAttempts.contains(endpointId)) {
      return;
    }

    final lastAttempt = _lastConnectionAttempt[endpointId];
    if (lastAttempt != null &&
        DateTime.now().difference(lastAttempt) < _reconnectCooldown) {
      return;
    }

    _lastConnectionAttempt[endpointId] = DateTime.now();
    connectionAttempts.add(endpointId);
    connectToDevice(endpointId);
  }

  // Request a connection to a discovered phone.
  Future<void> connectToDevice(String endpointId) async {
    if (connectedDevices.contains(endpointId)) return;

    connectionAttempts.add(endpointId);
    _lastConnectionAttempt[endpointId] = DateTime.now();

    try {
      await nearby.requestConnection(
        deviceName,
        endpointId,
        onConnectionInitiated: (id, info) {
          handleConnectionRequest(id, info);
        },
        onConnectionResult: (id, status) {
          handleConnectionResult(id, status);
        },
        onDisconnected: (id) {
          handleDisconnection(id);
        },
      );
    } catch (e) {
      connectionAttempts.remove(endpointId);
      _showMessage('Connection request failed: $e');
    }
  }

  // Automatically accept connections from LYNQ devices.
  void handleConnectionRequest(String id, ConnectionInfo info) {
    if (!mounted) return;

    if (info.endpointName.startsWith('LYNQ-')) {
      acceptConnection(id);
    } else {
      nearby.rejectConnection(id);
    }
  }

  // Accept a connection and listen for incoming messages.
  Future<void> acceptConnection(String id) async {
    try {
      await nearby.acceptConnection(
        id,
        onPayLoadRecieved: (endpointId, payload) {
          if (payload.type == PayloadType.BYTES && payload.bytes != null) {
            receiveSOSMessage(endpointId, payload.bytes!);
          }
        },
        onPayloadTransferUpdate: (endpointId, update) {
          if (update.status == PayloadStatus.FAILURE) {
            _showMessage('Message transfer failed.');
          }
        },
      );
    } catch (e) {
      _showMessage('Could not accept connection: $e');
    }
  }

  // Update connection status.
  void handleConnectionResult(String id, Status status) {
    if (!mounted) return;

    connectionAttempts.remove(id);

    setState(() {
      if (status == Status.CONNECTED) {
        connectedDevices.add(id);
        connectionStatus = 'Connected to ${connectedDevices.length} device(s)';
      } else {
        connectedDevices.remove(id);
        connectionStatus = 'Connection unsuccessful';
      }
    });

    _showMessage('Connection result: ${status.name}');
  }

  void handleDisconnection(String id) {
    if (!mounted) return;

    connectionAttempts.remove(id);

    setState(() {
      connectedDevices.remove(id);
      connectionStatus = connectedDevices.isEmpty
          ? 'Not connected'
          : 'Connected to ${connectedDevices.length} device(s)';
    });

    _showMessage('A device disconnected.');
  }

  // Send an SOS message to all connected devices.
  Future<void> sendSOS() async {
    if (connectedDevices.isEmpty) {
      _showMessage(
        'No connected LYNQ devices. Connect to a nearby phone first.',
      );
      return;
    }

    final messageId =
        '${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}';

    // Mark the original message as processed on the sender.
    processedMessageIds.add(messageId);

    final message = {
      'type': 'SOS',
      'messageId': messageId,
      'category': selectedCategory,
      'sender': deviceName,
      'latitude': currentPosition?.latitude,
      'longitude': currentPosition?.longitude,
      'timestamp': DateTime.now().toIso8601String(),
      'hopCount': 0,
    };

    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(message)));

    int successfulAttempts = 0;

    for (final endpointId in connectedDevices.toList()) {
      try {
        await nearby.sendBytesPayload(endpointId, bytes);
        successfulAttempts++;
      } catch (e) {
        debugPrint('SOS send failed: $e');
      }
    }

    if (successfulAttempts > 0) {
      _showMessage('SOS sent to $successfulAttempts connected device(s).');
    } else {
      _showMessage('SOS could not be delivered.');
    }
  }

  // Receive SOS requests and acceptance acknowledgements.
  Future<void> receiveSOSMessage(String endpointId, Uint8List bytes) async {
    try {
      final decoded = jsonDecode(utf8.decode(bytes));

      if (decoded is! Map<String, dynamic>) return;

      // Acknowledgements follow the reverse path of the original SOS.
      if (decoded['type'] == 'SOS_ACCEPTED') {
        await _handleSOSAcceptedMessage(endpointId, decoded);
        return;
      }

      if (decoded['type'] != 'SOS') return;

      final messageId = decoded['messageId']?.toString();

      if (messageId == null || messageId.isEmpty) return;

      // Ignore duplicate SOS requests to prevent repeated dialogs and loops.
      if (processedMessageIds.contains(messageId)) {
        debugPrint('Duplicate SOS ignored: $messageId');
        return;
      }

      processedMessageIds.add(messageId);
      previousHopByMessageId[messageId] = endpointId;

      final hopCount = decoded['hopCount'] is num
          ? (decoded['hopCount'] as num).toInt()
          : 0;

      if (!mounted) return;

      setState(() {
        receivedMessages.insert(0, decoded);
      });

      _showReceivedSOSDialog(decoded);

      if (hopCount >= maxHops) {
        debugPrint('Maximum hop limit reached for $messageId');
        return;
      }

      final forwardedMessage = {...decoded, 'hopCount': hopCount + 1};

      final forwardedBytes = Uint8List.fromList(
        utf8.encode(jsonEncode(forwardedMessage)),
      );

      int forwardedCount = 0;

      // Forward to every connected device except the device that sent it.
      for (final connectedId in connectedDevices.toList()) {
        if (connectedId == endpointId) continue;

        try {
          await nearby.sendBytesPayload(connectedId, forwardedBytes);
          forwardedCount++;
        } catch (e) {
          debugPrint('Could not forward SOS to $connectedId: $e');
        }
      }

      debugPrint(
        'SOS $messageId forwarded to $forwardedCount device(s). '
        'Hop: ${hopCount + 1}',
      );
    } catch (e) {
      debugPrint('Error processing incoming message: $e');
      _showMessage('Received an unreadable message.');
    }
  }

  // Show the SOS request in a centred dialog with Accept and Reject actions.
  Future<void> _showReceivedSOSDialog(Map<String, dynamic> message) async {
    if (!mounted) return;

    final messageId = message['messageId']?.toString();
    if (messageId == null || !activeSOSDialogs.add(messageId)) return;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Row(
            children: [
              Icon(Icons.warning_rounded, color: Colors.red, size: 28),
              SizedBox(width: 10),
              Expanded(child: Text('Emergency SOS Received')),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('A nearby LYNQ user needs your help.'),
              const SizedBox(height: 14),
              Text('Category: ${message['category'] ?? 'Emergency'}'),
              const SizedBox(height: 6),
              Text('Sender: ${message['sender'] ?? 'Unknown device'}'),
              const SizedBox(height: 6),
              const Text('Would you like to accept this request?'),
            ],
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          actions: [
            Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF168447),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: () async {
                      Navigator.of(dialogContext).pop();
                      activeSOSDialogs.remove(messageId);
                      await _sendSOSAccepted(message);
                      if (mounted) {
                        _openSOSDetailsPage(message);
                      }
                    },
                    child: const Text('Accept'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFC93636),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: () {
                      Navigator.of(dialogContext).pop();
                      activeSOSDialogs.remove(messageId);
                      _showMessage('SOS request rejected.');
                    },
                    child: const Text('Reject'),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );

    activeSOSDialogs.remove(messageId);
  }

  // Send acceptance to the previous device on the SOS route.
  Future<void> _sendSOSAccepted(Map<String, dynamic> message) async {
    final messageId = message['messageId']?.toString();
    if (messageId == null) return;

    final previousHop = previousHopByMessageId[messageId];
    if (previousHop == null) {
      _showMessage('Could not find a route to notify the SOS sender.');
      return;
    }

    final acknowledgement = {
      'type': 'SOS_ACCEPTED',
      'messageId': messageId,
      'acknowledgementId': '$messageId-$deviceName',
      'targetSender': message['sender']?.toString() ?? '',
      'responder': deviceName,
      'timestamp': DateTime.now().toIso8601String(),
    };

    try {
      final acknowledgementBytes = Uint8List.fromList(
        utf8.encode(jsonEncode(acknowledgement)),
      );
      await nearby.sendBytesPayload(previousHop, acknowledgementBytes);
      _showMessage('Your acceptance was sent to the SOS sender.');
    } catch (e) {
      debugPrint('Could not send SOS acceptance: $e');
      _showMessage('Could not send the acceptance. Stay nearby and retry.');
    }
  }

  // Deliver an acceptance back through the devices that forwarded the SOS.
  Future<void> _handleSOSAcceptedMessage(
    String endpointId,
    Map<String, dynamic> acknowledgement,
  ) async {
    final messageId = acknowledgement['messageId']?.toString();
    final acknowledgementId = acknowledgement['acknowledgementId']?.toString();

    if (messageId == null ||
        messageId.isEmpty ||
        acknowledgementId == null ||
        acknowledgementId.isEmpty) {
      return;
    }

    if (!processedAcknowledgementIds.add(acknowledgementId)) return;

    final targetSender = acknowledgement['targetSender']?.toString() ?? '';

    // This is the original sender's phone.
    if (targetSender == deviceName) {
      if (mounted) {
        await _showHelpIsOnTheWayDialog(acknowledgement);
      }
      return;
    }

    // Otherwise, relay the acknowledgement toward the original sender.
    final previousHop = previousHopByMessageId[messageId];
    if (previousHop == null || previousHop == endpointId) {
      debugPrint('No reverse SOS route available for $messageId');
      return;
    }

    try {
      final forwardedBytes = Uint8List.fromList(
        utf8.encode(jsonEncode(acknowledgement)),
      );
      await nearby.sendBytesPayload(previousHop, forwardedBytes);
    } catch (e) {
      debugPrint('Could not forward SOS acceptance: $e');
    }
  }

  // Notify the original sender that a nearby user accepted the SOS.
  Future<void> _showHelpIsOnTheWayDialog(
    Map<String, dynamic> acknowledgement,
  ) async {
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.check_circle_rounded,
                color: Color(0xFF168447),
                size: 58,
              ),
              const SizedBox(height: 14),
              const Text(
                'Help is on the way!',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF17324D),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '${acknowledgement['responder'] ?? 'A nearby LYNQ user'} '
                'has accepted your SOS request.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
          actions: [
            Center(
              child: TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('OK'),
              ),
            ),
          ],
        );
      },
    );
  }

  // Open the dedicated SOS details page from the notification or message card.
  void _openSOSDetailsPage(Map<String, dynamic> message) {
    final latitude = message['latitude'];
    final longitude = message['longitude'];

    if (latitude is! num || longitude is! num) {
      _showMessage('The sender location is unavailable for this SOS.');
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SOSDetailsPage(
          message: message,
          receiverPosition: currentPosition,
          offlineTileProvider: _offlineTileProvider,
        ),
      ),
    );
  }

  // Get current GPS location.
  Future<void> getCurrentLocation() async {
    if (isLoadingLocation) return;

    setState(() {
      isLoadingLocation = true;
      locationError = null;
    });

    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();

      if (!serviceEnabled) {
        throw Exception('Please enable Location/GPS.');
      }

      LocationPermission permission = await Geolocator.checkPermission();

      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw Exception('Location permission denied.');
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );

      if (!mounted) return;

      setState(() {
        currentPosition = position;
      });

      if (selectedSOSLocation == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;

          _mapController.move(
            LatLng(position.latitude, position.longitude),
            15,
          );
        });
      }
    } catch (e) {
      if (!mounted) return;

      setState(() {
        locationError = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          isLoadingLocation = false;
        });
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
    );
  }

  // Open the SOS details page when a message card is tapped.
  void _showSOSLocation(Map<String, dynamic> message) {
    _openSOSDetailsPage(message);
  }

  // Create map layers shared by the preview and expanded map.
  List<Widget> _buildMapLayers() {
    return [
      if (_offlineTileProvider != null)
        TileLayer(tileProvider: _offlineTileProvider!)
      else
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'com.zynex.lynq',
        ),

      MarkerLayer(
        markers: [
          if (currentPosition != null)
            Marker(
              point: LatLng(
                currentPosition!.latitude,
                currentPosition!.longitude,
              ),
              width: 45,
              height: 45,
              child: const Icon(
                Icons.my_location,
                color: Colors.blue,
                size: 35,
              ),
            ),

          if (selectedSOSLocation != null)
            Marker(
              point: selectedSOSLocation!,
              width: 50,
              height: 50,
              child: const Icon(Icons.location_on, color: Colors.red, size: 45),
            ),
        ],
      ),
    ];
  }

  // Open an expanded map.
  void _showExpandedMap() {
    final center =
        selectedSOSLocation ??
        (currentPosition != null
            ? LatLng(currentPosition!.latitude, currentPosition!.longitude)
            : const LatLng(20.5937, 78.9629));

    showDialog(
      context: context,
      builder: (dialogContext) {
        return Dialog.fullscreen(
          child: Scaffold(
            appBar: AppBar(
              title: const Text('Location Map'),
              leading: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(dialogContext),
              ),
            ),
            body: FlutterMap(
              options: MapOptions(initialCenter: center, initialZoom: 16),
              children: [
                ..._buildMapLayers(),

                const Positioned(
                  left: 12,
                  bottom: 12,
                  child: Text(
                    '© OpenStreetMap contributors',
                    style: TextStyle(
                      fontSize: 10,
                      color: Colors.black54,
                      backgroundColor: Colors.white70,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;

    nearby.stopAdvertising();
    nearby.stopDiscovery();
    nearby.stopAllEndpoints();

    _offlineTileProvider?.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const navy = Color(0xFF142B45);
    const blue = Color(0xFF1769AA);
    const muted = Color(0xFF65778A);
    const surface = Colors.white;

    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FB),
      body: SafeArea(
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 34),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Brand header
              Row(
                children: [
                  Container(
                    height: 48,
                    width: 48,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF2385C8), Color(0xFF12558F)],
                      ),
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: blue.withValues(alpha: 0.20),
                          blurRadius: 16,
                          offset: const Offset(0, 7),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.hub_rounded,
                      color: Colors.white,
                      size: 28,
                    ),
                  ),
                  const SizedBox(width: 13),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'LYNQ',
                        style: TextStyle(
                          color: navy,
                          fontSize: 27,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.2,
                          height: 1,
                        ),
                      ),
                      SizedBox(height: 5),
                      Text(
                        'CONNECTING BEYOND NETWORKS',
                        style: TextStyle(
                          color: muted,
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.05,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE6ECF2)),
                    ),
                    child: const Icon(
                      Icons.shield_outlined,
                      color: blue,
                      size: 21,
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 30),

              // Nearby connectivity
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Expanded(
                    child: Text(
                      'Nearby network',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.45,
                        color: navy,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: isAdvertising && isDiscovering
                          ? const Color(0xFFE7F6EE)
                          : const Color(0xFFFFF3E5),
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(
                        color: isAdvertising && isDiscovering
                            ? const Color(0xFFCBEBD8)
                            : const Color(0xFFF7DFC2),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isAdvertising && isDiscovering
                                ? const Color(0xFF23965B)
                                : const Color(0xFFE28A28),
                          ),
                        ),
                        const SizedBox(width: 7),
                        Text(
                          isAdvertising && isDiscovering
                              ? 'Searching'
                              : 'Not searching',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: isAdvertising && isDiscovering
                                ? const Color(0xFF187346)
                                : const Color(0xFFAD641C),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '$connectionStatus  ·  $deviceName',
                style: const TextStyle(
                  color: muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 14),

              _sectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Connected devices',
                            style: TextStyle(
                              color: navy,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: (isAdvertising || isDiscovering)
                              ? null
                              : startNearby,
                          icon: const Icon(Icons.radar_rounded, size: 17),
                          label: const Text('Search'),
                          style: TextButton.styleFrom(
                            foregroundColor: blue,
                            textStyle: const TextStyle(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    if (connectedDevices.isEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 15,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF6F9FC),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: const Row(
                          children: [
                            Icon(
                              Icons.devices_other_rounded,
                              color: Color(0xFF91A1B1),
                              size: 20,
                            ),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'No devices connected yet.',
                                style: TextStyle(
                                  color: muted,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      ...connectedDevices.map((id) {
                        final name = discoveredDevices[id] ?? 'LYNQ device';
                        return Container(
                          margin: const EdgeInsets.only(top: 7),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF3F9FF),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.smartphone_rounded,
                                color: blue,
                                size: 21,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      name,
                                      style: const TextStyle(
                                        color: navy,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const Text(
                                      'Connected',
                                      style: TextStyle(
                                        color: Color(0xFF238451),
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const Icon(
                                Icons.check_circle_rounded,
                                color: Color(0xFF23965B),
                                size: 20,
                              ),
                            ],
                          ),
                        );
                      }),
                    if (discoveredDevices.entries.any(
                      (entry) =>
                          !connectedDevices.contains(entry.key) &&
                          !connectionAttempts.contains(entry.key),
                    )) ...[
                      const Padding(
                        padding: EdgeInsets.only(top: 14, bottom: 5),
                        child: Text(
                          'AVAILABLE NEARBY',
                          style: TextStyle(
                            color: muted,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1,
                          ),
                        ),
                      ),
                      ...discoveredDevices.entries
                          .where(
                            (entry) =>
                                !connectedDevices.contains(entry.key) &&
                                !connectionAttempts.contains(entry.key),
                          )
                          .map(
                            (entry) => Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.phone_android_rounded,
                                    color: muted,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      entry.value,
                                      style: const TextStyle(
                                        color: navy,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => connectToDevice(entry.key),
                                    child: const Text('Connect'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 22),

              // Location card
              _sectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          height: 36,
                          width: 36,
                          decoration: BoxDecoration(
                            color: const Color(0xFFEAF4FD),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: const Icon(
                            Icons.location_on_rounded,
                            color: blue,
                            size: 21,
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            'Your location',
                            style: TextStyle(
                              color: navy,
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: isLoadingLocation
                              ? null
                              : getCurrentLocation,
                          tooltip: 'Refresh location',
                          style: IconButton.styleFrom(
                            backgroundColor: const Color(0xFFF2F6FA),
                          ),
                          icon: isLoadingLocation
                              ? const SizedBox(
                                  height: 18,
                                  width: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(
                                  Icons.refresh_rounded,
                                  color: blue,
                                  size: 21,
                                ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 13),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: SizedBox(
                        height: 205,
                        child: Stack(
                          children: [
                            FlutterMap(
                              mapController: _mapController,
                              options: MapOptions(
                                initialCenter: selectedSOSLocation ??
                                    (currentPosition != null
                                        ? LatLng(
                                            currentPosition!.latitude,
                                            currentPosition!.longitude,
                                          )
                                        : const LatLng(20.5937, 78.9629)),
                                initialZoom: 15,
                              ),
                              children: _buildMapLayers(),
                            ),
                            const Positioned(
                              left: 9,
                              bottom: 7,
                              child: Text(
                                '© OpenStreetMap contributors',
                                style: TextStyle(
                                  fontSize: 9,
                                  color: Colors.black54,
                                  backgroundColor: Colors.white70,
                                ),
                              ),
                            ),
                            Positioned(
                              right: 10,
                              bottom: 10,
                              child: Material(
                                color: Colors.white,
                                shape: const CircleBorder(),
                                elevation: 4,
                                child: IconButton(
                                  icon: const Icon(
                                    Icons.open_in_full_rounded,
                                    size: 19,
                                    color: navy,
                                  ),
                                  tooltip: 'Expand map',
                                  onPressed: _showExpandedMap,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 11),
                    Row(
                      children: [
                        Icon(
                          currentPosition != null
                              ? Icons.my_location_rounded
                              : Icons.info_outline_rounded,
                          color: currentPosition != null ? blue : muted,
                          size: 16,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            selectedSOSLocation != null
                                ? 'Showing location shared by ${selectedSOSSender ?? 'SOS sender'}'
                                : currentPosition != null
                                    ? 'Your current location is marked in blue'
                                    : isLoadingLocation
                                        ? 'Fetching your location...'
                                        : locationError ??
                                            'Waiting for your location',
                            style: const TextStyle(
                              fontSize: 11,
                              color: muted,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 29),

              // Emergency category
              const Text(
                'Emergency category',
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.45,
                  color: navy,
                ),
              ),
              const SizedBox(height: 5),
              const Text(
                'Choose the type of assistance you need.',
                style: TextStyle(color: muted, fontSize: 13),
              ),
              const SizedBox(height: 15),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: categories.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: 1.9,
                ),
                itemBuilder: (context, index) {
                  final category = categories[index];
                  final isSelected = selectedCategory == category['name'];

                  return Semantics(
                    button: true,
                    selected: isSelected,
                    label: '${category['name']} emergency category',
                    child: GestureDetector(
                      onTap: () {
                        setState(() {
                          selectedCategory = category['name'];
                        });
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? const Color(0xFFEAF4FD)
                              : surface,
                          borderRadius: BorderRadius.circular(17),
                          border: Border.all(
                            color: isSelected
                                ? blue
                                : const Color(0xFFE5EBF1),
                            width: isSelected ? 1.7 : 1,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF17324D).withValues(
                                alpha: isSelected ? 0.07 : 0.035,
                              ),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              category['icon'],
                              color: blue,
                              size: 25,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              category['name'],
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: navy,
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                            ),
                            if (isSelected) ...[
                              const SizedBox(height: 5),
                              const Text(
                                'SELECTED',
                                style: TextStyle(
                                  color: blue,
                                  fontSize: 8,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1,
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

              const SizedBox(height: 31),

              // SOS action
              const Center(
                child: Text(
                  'Need emergency help?',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.6,
                    color: navy,
                  ),
                ),
              ),
              const SizedBox(height: 7),
              const Center(
                child: Text(
                  'Send an emergency request to nearby LYNQ devices.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: muted,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
              ),
              const SizedBox(height: 21),
              Center(
                child: GestureDetector(
                  onTap: sendSOS,
                  child: Container(
                    height: 158,
                    width: 158,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFFFF4052), Color(0xFFD91432)],
                      ),
                      border: Border.all(
                        color: Colors.white,
                        width: 6,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFE91E36).withValues(alpha: 0.23),
                          blurRadius: 25,
                          spreadRadius: 2,
                          offset: const Offset(0, 9),
                        ),
                      ],
                    ),
                    child: const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'SOS',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 31,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 2.2,
                              height: 1,
                            ),
                          ),
                          SizedBox(height: 7),
                          Text(
                            'SEND ALERT',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 32),

              // Received SOS requests
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'SOS messages',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        color: navy,
                      ),
                    ),
                  ),
                  if (receivedMessages.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFEDEF),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '${receivedMessages.length} received',
                        style: const TextStyle(
                          color: Color(0xFFC82B3D),
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (receivedMessages.isEmpty)
                _sectionCard(
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Icon(
                          Icons.inbox_outlined,
                          color: Color(0xFF9AA9B8),
                          size: 22,
                        ),
                        SizedBox(width: 11),
                        Expanded(
                          child: Text(
                            'No SOS messages received yet.',
                            style: TextStyle(
                              color: muted,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ...receivedMessages.map((message) {
                final latitude = message['latitude'];
                final longitude = message['longitude'];
                final hasLocation = latitude is num && longitude is num;
                final timestamp = DateTime.tryParse(
                  message['timestamp']?.toString() ?? '',
                );
                final readableTime = timestamp == null
                    ? 'Time unavailable'
                    : '${timestamp.day.toString().padLeft(2, '0')}/'
                        '${timestamp.month.toString().padLeft(2, '0')}/'
                        '${timestamp.year}  '
                        '${timestamp.hour.toString().padLeft(2, '0')}:'
                        '${timestamp.minute.toString().padLeft(2, '0')}';

                return Container(
                  margin: const EdgeInsets.only(bottom: 11),
                  child: Material(
                    color: surface,
                    borderRadius: BorderRadius.circular(17),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(17),
                      onTap: () => _showSOSLocation(message),
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(17),
                          border: Border.all(
                            color: const Color(0xFFE5EBF1),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  height: 36,
                                  width: 36,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFECEE),
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                  child: const Icon(
                                    Icons.warning_amber_rounded,
                                    color: Color(0xFFD92D43),
                                    size: 21,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'Requesting ${message['category'] ?? 'help'}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: navy,
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  color: muted,
                                ),
                              ],
                            ),
                            const SizedBox(height: 13),
                            Row(
                              children: [
                                const Icon(
                                  Icons.person_outline_rounded,
                                  size: 16,
                                  color: muted,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'From: ${message['sender'] ?? 'Unknown device'}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: muted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Icon(
                                  Icons.location_on_outlined,
                                  size: 16,
                                  color: hasLocation
                                      ? const Color(0xFFD92D43)
                                      : muted,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  hasLocation
                                      ? 'Tap to view location on map'
                                      : 'Location unavailable',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: muted,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                const Icon(
                                  Icons.access_time_rounded,
                                  size: 16,
                                  color: muted,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  readableTime,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: muted,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }),

              const SizedBox(height: 24),
              const Center(
                child: Text(
                  'LYNQ  ·  Connecting Beyond Networks',
                  style: TextStyle(
                    color: Color(0xFF8796A5),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Reusable white card
  Widget _sectionCard({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(19),
        border: Border.all(color: const Color(0xFFE7EDF3)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF18334D).withValues(alpha: 0.035),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: child,
    );
  }
}

// Dedicated page showing both locations and the received SOS information.
class SOSDetailsPage extends StatelessWidget {
  const SOSDetailsPage({
    super.key,
    required this.message,
    required this.receiverPosition,
    required this.offlineTileProvider,
  });

  final Map<String, dynamic> message;
  final Position? receiverPosition;
  final MbTilesTileProvider? offlineTileProvider;

  String _formatTime() {
    final timestamp = DateTime.tryParse(message['timestamp']?.toString() ?? '');

    if (timestamp == null) return 'Time unavailable';

    return '${timestamp.day.toString().padLeft(2, '0')}/'
        '${timestamp.month.toString().padLeft(2, '0')}/'
        '${timestamp.year}  '
        '${timestamp.hour.toString().padLeft(2, '0')}:'
        '${timestamp.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final senderLatitude = message['latitude'] as num;
    final senderLongitude = message['longitude'] as num;

    final senderLocation = LatLng(
      senderLatitude.toDouble(),
      senderLongitude.toDouble(),
    );

    final receiverLocation = receiverPosition == null
        ? null
        : LatLng(receiverPosition!.latitude, receiverPosition!.longitude);

    final mapCenter = receiverLocation == null
        ? senderLocation
        : LatLng(
            (senderLocation.latitude + receiverLocation.latitude) / 2,
            (senderLocation.longitude + receiverLocation.longitude) / 2,
          );

    final points = <LatLng>[senderLocation, ?receiverLocation];

    final bounds = LatLngBounds.fromPoints(points);

    final placeText =
        'Lat ${senderLocation.latitude.toStringAsFixed(5)}, '
        'Long ${senderLocation.longitude.toStringAsFixed(5)}';

    return Scaffold(
      backgroundColor: const Color(0xFFF5F7FA),
      appBar: AppBar(
        title: const Text('Emergency Details'),
        backgroundColor: const Color(0xFFF5F7FA),
      ),
      body: Column(
        children: [
          // Top half: map with sender and receiver markers.
          SizedBox(
            height: MediaQuery.of(context).size.height * 0.48,
            width: double.infinity,
            child: Stack(
              children: [
                FlutterMap(
                  options: MapOptions(
                    initialCenter: mapCenter,
                    initialZoom: 13,
                    initialCameraFit: CameraFit.bounds(
                      bounds: bounds,
                      padding: const EdgeInsets.all(48),
                      maxZoom: 16,
                    ),
                  ),
                  children: [
                    if (offlineTileProvider != null)
                      TileLayer(tileProvider: offlineTileProvider!)
                    else
                      TileLayer(
                        urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'com.zynex.lynq',
                      ),
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: senderLocation,
                          width: 110,
                          height: 62,
                          child: const Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.location_on,
                                color: Colors.red,
                                size: 36,
                              ),
                              Text(
                                'SOS Sender',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.red,
                                  backgroundColor: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (receiverLocation != null)
                          Marker(
                            point: receiverLocation,
                            width: 110,
                            height: 62,
                            child: const Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.my_location,
                                  color: Colors.blue,
                                  size: 32,
                                ),
                                Text(
                                  'Your Location',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.blue,
                                    backgroundColor: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
                const Positioned(
                  left: 10,
                  bottom: 8,
                  child: Text(
                    '© OpenStreetMap contributors',
                    style: TextStyle(
                      fontSize: 10,
                      color: Colors.black54,
                      backgroundColor: Colors.white70,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Bottom half: SOS details.
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'SOS Information',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF17324D),
                    ),
                  ),
                  const SizedBox(height: 18),
                  _detailRow(
                    Icons.warning_rounded,
                    'Category',
                    message['category']?.toString() ?? 'Unknown',
                  ),
                  const SizedBox(height: 16),
                  _detailRow(Icons.access_time, 'Time', _formatTime()),
                  const SizedBox(height: 16),
                  _detailRow(Icons.location_on_outlined, 'Place', placeText),
                  const SizedBox(height: 16),
                  _detailRow(
                    Icons.person_outline,
                    'Sender',
                    message['sender']?.toString() ?? 'Unknown device',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(IconData icon, String title, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: const Color(0xFF1769AA), size: 22),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
              ),
              const SizedBox(height: 3),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF17324D),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
