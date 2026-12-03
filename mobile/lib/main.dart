import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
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
        scaffoldBackgroundColor: const Color(0xFFF5F7FA),
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1769AA)),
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

      final locationEnabled = await Geolocator.isLocationServiceEnabled();

      if (!locationEnabled) {
        _showMessage('Please turn on Location/GPS.');
        return false;
      }

      return true;
    } catch (e) {
      _showMessage('Permission error: $e');
      return false;
    }
  }

  // Start advertising and discovering nearby LYNQ phones.
  Future<void> startNearby() async {
    if (isAdvertising || isDiscovering) return;

    final permissionsGranted = await requestNearbyPermissions();

    if (!permissionsGranted || !mounted) return;

    await getCurrentLocation();

    try {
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
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // LYNQ header
              Row(
                children: [
                  Container(
                    height: 46,
                    width: 46,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1769AA),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: const Icon(
                      Icons.hub_rounded,
                      color: Colors.white,
                      size: 27,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Text(
                    'LYNQ',
                    style: TextStyle(
                      fontSize: 25,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 2,
                      color: Color(0xFF17324D),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 24),

              // Nearby Devices
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Nearby Devices',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF17324D),
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: isAdvertising && isDiscovering
                          ? const Color(0xFFE5F5EC)
                          : const Color(0xFFFFF3E0),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      isAdvertising && isDiscovering
                          ? 'Searching'
                          : 'Not searching',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isAdvertising && isDiscovering
                            ? Colors.green.shade800
                            : Colors.orange.shade900,
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 5),

              Text(
                '$connectionStatus • $deviceName',
                style: const TextStyle(color: Colors.blueGrey, fontSize: 11),
              ),

              const SizedBox(height: 10),

              _sectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Connected Devices',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        TextButton(
                          onPressed: (isAdvertising || isDiscovering)
                              ? null
                              : startNearby,
                          child: const Text('Search'),
                        ),
                      ],
                    ),

                    if (connectedDevices.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'No devices connected yet.',
                          style: TextStyle(
                            color: Colors.blueGrey,
                            fontSize: 12,
                          ),
                        ),
                      )
                    else
                      ...connectedDevices.map((id) {
                        final name = discoveredDevices[id] ?? 'LYNQ device';

                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(
                            Icons.smartphone,
                            color: Color(0xFF1769AA),
                          ),
                          title: Text(name),
                          subtitle: const Text('Connected'),
                          trailing: const Icon(
                            Icons.check_circle,
                            color: Colors.green,
                          ),
                        );
                      }),

                    if (discoveredDevices.isNotEmpty) ...[
                      const Divider(),
                      const Text(
                        'Other nearby devices',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      ...discoveredDevices.entries
                          .where(
                            (entry) =>
                                !connectedDevices.contains(entry.key) &&
                                !connectionAttempts.contains(entry.key),
                          )
                          .map(
                            (entry) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(
                                Icons.phone_android,
                                color: Colors.blueGrey,
                              ),
                              title: Text(entry.value),
                              trailing: TextButton(
                                onPressed: () => connectToDevice(entry.key),
                                child: const Text('Connect'),
                              ),
                            ),
                          ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 22),

              // Your Location and map preview
              _sectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.location_on, color: Color(0xFF1769AA)),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Your Location',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: isLoadingLocation
                              ? null
                              : getCurrentLocation,
                          icon: const Icon(Icons.refresh),
                          tooltip: 'Refresh location',
                        ),
                      ],
                    ),

                    const SizedBox(height: 5),

                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        height: 190,
                        child: Stack(
                          children: [
                            FlutterMap(
                              mapController: _mapController,
                              options: MapOptions(
                                initialCenter:
                                    selectedSOSLocation ??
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

                            // Map attribution
                            const Positioned(
                              left: 8,
                              bottom: 5,
                              child: Text(
                                '© OpenStreetMap contributors',
                                style: TextStyle(
                                  fontSize: 9,
                                  color: Colors.black54,
                                  backgroundColor: Colors.white70,
                                ),
                              ),
                            ),

                            // Expand map button
                            Positioned(
                              right: 8,
                              bottom: 8,
                              child: Material(
                                color: Colors.white,
                                shape: const CircleBorder(),
                                elevation: 3,
                                child: IconButton(
                                  icon: const Icon(
                                    Icons.open_in_full,
                                    size: 19,
                                    color: Color(0xFF17324D),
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

                    const SizedBox(height: 8),

                    Text(
                      selectedSOSLocation != null
                          ? 'Showing location shared by ${selectedSOSSender ?? 'SOS sender'}'
                          : currentPosition != null
                          ? 'Your current location is marked in blue'
                          : isLoadingLocation
                          ? 'Fetching your location...'
                          : locationError ?? 'Waiting for your location',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.blueGrey,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 25),
              // Emergency Category
              const Text(
                'Emergency Category',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF17324D),
                ),
              ),

              const SizedBox(height: 12),

              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: categories.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: 2.1,
                ),
                itemBuilder: (context, index) {
                  final category = categories[index];

                  final isSelected = selectedCategory == category['name'];

                  return GestureDetector(
                    onTap: () {
                      setState(() {
                        selectedCategory = category['name'];
                      });
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        color: isSelected
                            ? const Color(0xFFE4F0FC)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isSelected
                              ? const Color(0xFF1769AA)
                              : const Color(0xFFE3EAF0),
                          width: isSelected ? 1.8 : 1,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            category['icon'],
                            color: const Color(0xFF1769AA),
                            size: 23,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              category['name'],
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),

              const SizedBox(height: 25),

              // Emergency help heading
              const Center(
                child: Text(
                  'Need Emergency Help?',
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF17324D),
                  ),
                ),
              ),

              const SizedBox(height: 6),

              const Center(
                child: Text(
                  'Send an emergency request to nearby LYNQ devices.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.blueGrey, fontSize: 12),
                ),
              ),

              const SizedBox(height: 20),

              // Single SOS button
              Center(
                child: GestureDetector(
                  onTap: sendSOS,
                  child: Container(
                    height: 150,
                    width: 150,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFFE91E36),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.red.withValues(alpha: 0.22),
                          blurRadius: 24,
                          spreadRadius: 4,
                        ),
                      ],
                    ),
                    child: const Center(
                      child: Text(
                        'SOS',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 30,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 28),

              // SOS Messages
              const Text(
                'SOS Messages',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF17324D),
                ),
              ),

              const SizedBox(height: 10),

              if (receivedMessages.isEmpty)
                _sectionCard(
                  child: const Text(
                    'No SOS messages received yet.',
                    style: TextStyle(color: Colors.blueGrey, fontSize: 12),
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
                  margin: const EdgeInsets.only(bottom: 10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(15),
                    onTap: () => _showSOSLocation(message),
                    child: _sectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.warning_rounded,
                                color: Colors.red,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Requesting ${message['category'] ?? 'help'}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF17324D),
                                  ),
                                ),
                              ),
                              const Icon(
                                Icons.chevron_right,
                                color: Colors.blueGrey,
                              ),
                            ],
                          ),

                          const SizedBox(height: 9),

                          Row(
                            children: [
                              const Icon(
                                Icons.person_outline,
                                size: 17,
                                color: Colors.blueGrey,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(
                                  'From: ${message['sender'] ?? 'Unknown device'}',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 6),

                          Row(
                            children: [
                              Icon(
                                Icons.location_on_outlined,
                                size: 17,
                                color: hasLocation ? Colors.red : Colors.grey,
                              ),
                              const SizedBox(width: 7),
                              Text(
                                hasLocation
                                    ? 'Tap to view location on map'
                                    : 'Location unavailable',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ),

                          const SizedBox(height: 6),

                          Row(
                            children: [
                              const Icon(
                                Icons.access_time,
                                size: 17,
                                color: Colors.blueGrey,
                              ),
                              const SizedBox(width: 7),
                              Text(
                                readableTime,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Colors.blueGrey,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),

              const SizedBox(height: 20),

              const Center(
                child: Text(
                  'LYNQ • Connecting Beyond Networks',
                  style: TextStyle(color: Colors.blueGrey, fontSize: 11),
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
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: const Color(0xFFE3EAF0)),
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

    final points = <LatLng>[
      senderLocation,
      if (receiverLocation != null) receiverLocation,
    ];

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
