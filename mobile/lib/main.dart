import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:nearby_connections/nearby_connections.dart';
import 'package:permission_handler/permission_handler.dart';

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
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1769AA),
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

  final String deviceName =
      'LYNQ-${Random().nextInt(9000) + 1000}';

  String selectedCategory = 'Medical';

  Position? currentPosition;
  bool isLoadingLocation = false;
  String? locationError;

  final MapController _mapController = MapController();
  
  LatLng? selectedSOSLocation;
  String? selectedSOSSender;

  bool isAdvertising = false;
  bool isDiscovering = false;

  String connectionStatus = 'Not connected';

  final Map<String, String> discoveredDevices = {};
  final Set<String> connectedDevices = {};

  final Set<String> connectionAttempts = {};

  final List<Map<String, dynamic>> receivedMessages = [];

  final List<Map<String, dynamic>> categories = [
    {
      'name': 'Medical',
      'icon': Icons.medical_services_outlined,
    },
    {
      'name': 'Rescue',
      'icon': Icons.health_and_safety_outlined,
    },
    {
      'name': 'Food & Water',
      'icon': Icons.water_drop_outlined,
    },
    {
      'name': 'Shelter',
      'icon': Icons.home_outlined,
    },
  ];

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      startNearby();
    });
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

    final nearbyWifi =
        await Permission.nearbyWifiDevices.request();

    if (!nearbyWifi.isGranted) {
      _showMessage('Please grant Nearby Devices permission.');
      return false;
    }

    final locationEnabled =
        await Geolocator.isLocationServiceEnabled();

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

    final permissionsGranted =
        await requestNearbyPermissions();

    if (!permissionsGranted || !mounted) return;

    await getCurrentLocation();

    try {
      final advertisingStarted =
          await nearby.startAdvertising(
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

      final discoveryStarted =
          await nearby.startDiscovery(
        deviceName,
        Strategy.P2P_CLUSTER,
        onEndpointFound: (id, name, serviceId) {
          if (!mounted) return;

          if (serviceId == lynqServiceId) {
            setState(() {
              discoveredDevices[id] = name;
            });

            if (deviceName.compareTo(name) < 0 &&
               !connectedDevices.contains(id) &&
               !connectionAttempts.contains(id)) {
             connectionAttempts.add(id);
             connectToDevice(id);
            }
          }
        },
        onEndpointLost: (id) {
          if (!mounted) return;

          setState(() {
            discoveredDevices.remove(id);
          });
        },
        serviceId: lynqServiceId,
      );

      if (!mounted) return;

      setState(() {
        isAdvertising = advertisingStarted;
        isDiscovering = discoveryStarted;
        connectionStatus = 'Searching for nearby LYNQ devices';
      });

      _showMessage(
        'Nearby mode started. Looking for other LYNQ phones.',
      );
    } catch (e) {
      _showMessage('Could not start nearby mode: $e');
    }
  }

  // Request a connection to a discovered phone.
  Future<void> connectToDevice(String endpointId) async {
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

      _showMessage('Connection request sent.');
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
          if (payload.type == PayloadType.BYTES &&
              payload.bytes != null) {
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
        connectionStatus =
            'Connected to ${connectedDevices.length} device(s)';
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

    final message = {
      'type': 'SOS',
      'messageId':
          '${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}',
      'category': selectedCategory,
      'sender': deviceName,
      'latitude': currentPosition?.latitude,
      'longitude': currentPosition?.longitude,
      'timestamp': DateTime.now().toIso8601String(),
    };

    final bytes = Uint8List.fromList(
      utf8.encode(jsonEncode(message)),
    );

    int successfulAttempts = 0;

    for (final endpointId in connectedDevices.toList()) {
      try {
        await nearby.sendBytesPayload(endpointId, bytes);
        successfulAttempts++;
      } catch (e) {
        _showMessage(
          'Could not send to a connected device: $e',
        );
      }
    }

    if (successfulAttempts > 0) {
      _showMessage(
        'SOS sent to $successfulAttempts connected device(s).',
      );
    }
  }

  // Receive and display an SOS message.
  void receiveSOSMessage(String endpointId, Uint8List bytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bytes));

      if (decoded is! Map<String, dynamic> ||
          decoded['type'] != 'SOS') {
        return;
      }

      if (!mounted) return;

      setState(() {
        receivedMessages.insert(0, decoded);
      });

      _showMessage(
        'SOS received: ${decoded['category']}',
      );
    } catch (e) {
      _showMessage('Received an unreadable message.');
    }
  }

  // Get current GPS location.
  Future<void> getCurrentLocation() async {
    if (isLoadingLocation) return;

    setState(() {
      isLoadingLocation = true;
      locationError = null;
    });

    try {
      final serviceEnabled =
          await Geolocator.isLocationServiceEnabled();

      if (!serviceEnabled) {
        throw Exception('Please enable Location/GPS.');
      }

      LocationPermission permission =
          await Geolocator.checkPermission();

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
        locationError =
            e.toString().replaceFirst('Exception: ', '');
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
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  void dispose() {
    nearby.stopAdvertising();
    nearby.stopDiscovery();
    nearby.stopAllEndpoints();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // LYNQ header
              Row(
                children: [
                  Container(
                    height: 48,
                    width: 48,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1769AA),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.hub_rounded,
                      color: Colors.white,
                      size: 28,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'LYNQ',
                        style: TextStyle(
                          fontSize: 25,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 2,
                          color: Color(0xFF17324D),
                        ),
                      ),
                      Text(
                        'Emergency Communication',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.blueGrey,
                        ),
                      ),
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 25),

              // Offline status
              _sectionCard(
                child: const Row(
                  children: [
                    Icon(
                      Icons.wifi_off_rounded,
                      color: Colors.orange,
                      size: 25,
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Offline Communication',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Connect to nearby LYNQ devices without internet.',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.blueGrey,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 22),

              const Text(
                'Nearby Devices',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF17324D),
                ),
              ),

              const SizedBox(height: 8),

              Text(
                'Device ID: $deviceName',
                style: const TextStyle(
                  color: Colors.blueGrey,
                  fontSize: 12,
                ),
              ),

              const SizedBox(height: 12),

              _sectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          connectedDevices.isEmpty
                              ? Icons.bluetooth_searching
                              : Icons.bluetooth_connected,
                          color: connectedDevices.isEmpty
                              ? Colors.orange
                              : Colors.green,
                          size: 24,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            connectionStatus,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 15),

                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed:
                            (isAdvertising || isDiscovering)
                                ? null
                                : startNearby,
                        icon: const Icon(Icons.radar),
                        label: const Text('Start Nearby Mode'),
                      ),
                    ),

                    if (isAdvertising || isDiscovering)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'Your phone is advertising and searching.',
                          style: TextStyle(
                            color: Colors.green,
                            fontSize: 12,
                          ),
                        ),
                      ),

                    const Divider(height: 25),

                    const Text(
                      'Discovered LYNQ Devices',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                      ),
                    ),

                    const SizedBox(height: 10),

                    if (discoveredDevices.isEmpty)
                      const Text(
                        'No devices found yet. Start Nearby Mode on both phones.',
                        style: TextStyle(
                          color: Colors.blueGrey,
                          fontSize: 12,
                        ),
                      ),

                    ...discoveredDevices.entries.map((entry) {
                      final alreadyConnected =
                          connectedDevices.contains(entry.key);

                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(
                          Icons.smartphone,
                          color: Color(0xFF1769AA),
                        ),
                        title: Text(entry.value),
                        subtitle: Text(
                          alreadyConnected
                              ? 'Connected'
                              : 'Nearby device found',
                        ),
                        trailing: alreadyConnected
                            ? const Icon(
                                Icons.check_circle,
                                color: Colors.green,
                              )
                            : TextButton(
                                onPressed: () =>
                                    connectToDevice(entry.key),
                                child: const Text('Connect'),
                              ),
                      );
                    }),

                    if (connectedDevices.isNotEmpty)
                      TextButton.icon(
                        onPressed: () async {
                          await nearby.stopAllEndpoints();

                          if (!mounted) return;

                          setState(() {
                            connectedDevices.clear();
                            connectionStatus = 'Not connected';
                          });
                        },
                        icon: const Icon(Icons.link_off),
                        label: const Text('Disconnect All'),
                      ),
                  ],
                ),
              ),

              const SizedBox(height: 28),

              const Text(
                'Need Emergency Help?',
                style: TextStyle(
                  fontSize: 23,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF17324D),
                ),
              ),

              const SizedBox(height: 7),

              const Text(
                'Send an emergency request to connected LYNQ devices.',
                style: TextStyle(
                  color: Colors.blueGrey,
                  fontSize: 13,
                ),
              ),

              const SizedBox(height: 25),

              // SOS button
              Center(
                child: GestureDetector(
                  onTap: sendSOS,
                  child: Container(
                    height: 180,
                    width: 180,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFFE53935),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.red.withValues(alpha: 0.22),
                          blurRadius: 25,
                          spreadRadius: 5,
                        ),
                      ],
                    ),
                    child: const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.sos_rounded,
                          color: Colors.white,
                          size: 70,
                        ),
                        Text(
                          'SEND SOS',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 18),

              const Center(
                child: Text(
                  'Select your emergency type below',
                  style: TextStyle(
                    color: Colors.blueGrey,
                    fontSize: 13,
                  ),
                ),
              ),

              const SizedBox(height: 25),

              const Text(
                'Emergency Category',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF17324D),
                ),
              ),

              const SizedBox(height: 14),

              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: categories.length,
                gridDelegate:
                    const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: 2.1,
                ),
                itemBuilder: (context, index) {
                  final category = categories[index];

                  final isSelected =
                      selectedCategory == category['name'];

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

              // GPS location with map preview and SOS sender marker
              _sectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Row(
                          children: [
                            Icon(
                              Icons.location_on,
                              color: Color(0xFF1769AA),
                            ),
                            SizedBox(width: 8),
                            Text(
                              'Your Location',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                          ],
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
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        height: 190,
                        child: FlutterMap(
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
                          children: [
                            TileLayer(
                              urlTemplate:
                                  'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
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
                                    child: const Icon(
                                      Icons.location_on,
                                      color: Colors.red,
                                      size: 45,
                                    ),
                                  ),
                              ],
                            ),
                            RichAttributionWidget(
                              attributions: [
                                TextSourceAttribution(
                                  'OpenStreetMap contributors',
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      selectedSOSLocation != null
                          ? 'SOS location: ${selectedSOSSender ?? 'Sender'}'
                          : currentPosition != null
                              ? 'Your current position on the map'
                              : isLoadingLocation
                                  ? 'Fetching your location...'
                                  : locationError ?? 'Waiting for location. You can still open an SOS location.',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.blueGrey,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 25),

              // Received SOS messages
              const Text(
                'Received SOS Messages',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF17324D),
                ),
              ),

              const SizedBox(height: 10),

              if (receivedMessages.isEmpty)
                _sectionCard(
                  child: const Text(
                    'No SOS messages received yet.',
                    style: TextStyle(
                      color: Colors.blueGrey,
                      fontSize: 12,
                    ),
                  ),
                ),

              ...receivedMessages.map((message) {
                return InkWell(
                  borderRadius: BorderRadius.circular(15),
                  onTap: () {
                    final latitude = message['latitude'];
                    final longitude = message['longitude'];

                    if (latitude is! num || longitude is! num) {
                      _showMessage(
                        'Location is unavailable for this SOS.',
                      );
                      return;
                    }

                    final location = LatLng(
                      latitude.toDouble(),
                      longitude.toDouble(),
                    );

                    setState(() {
                      selectedSOSLocation = location;
                      selectedSOSSender = message['sender']?.toString();
                    });

                    // Move the map after the selected SOS marker is rebuilt.
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted) return;
                      _mapController.move(location, 15);
                    });

                    _showMessage(
                      'Showing ${message['sender']} location on map.',
                    );
                  },
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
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
                            Text(
                              'SOS: ${message['category']}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                color: Colors.red,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text('From: ${message['sender']}'),
                        const SizedBox(height: 4),
                        Text(
                          'Location: ${message['latitude'] ?? 'Unavailable'}, '
                          '${message['longitude'] ?? 'Unavailable'}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Time: ${message['timestamp']}',
                          style: const TextStyle(fontSize: 11),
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
                  style: TextStyle(
                    color: Colors.blueGrey,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionCard({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: const Color(0xFFE3EAF0),
        ),
      ),
      child: child,
    );
  }
}
