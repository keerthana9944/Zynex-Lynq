# LYNQ – Offline Emergency Communication System

**Team:** Zynex  
**Hackathon:** SolveX Hackathon 2026  
**Tagline:** *When the world disconnects, we connect.*

## 1. Project Overview

LYNQ is an offline emergency communication application designed to help people communicate during emergencies when internet connectivity is unavailable or unreliable.

The application uses Bluetooth and Google Nearby Connections to discover and connect nearby LYNQ devices. Users can send emergency SOS messages containing their emergency category, device information, and GPS coordinates.

LYNQ also implements multi-hop SOS forwarding, allowing connected devices to relay emergency messages to other nearby devices, extending communication beyond a direct connection.

## 2. Key Features

### 2.1 Automatic Nearby Device Discovery
- Automatically discovers nearby LYNQ devices when the application opens.
- Uses Google Nearby Connections.
- Uses the P2P_CLUSTER communication strategy.
- Automatically requests connections with discovered LYNQ devices.
- Provides a manual connection retry option when automatic connection attempts are unsuccessful.

### 2.2 Emergency SOS
- Send SOS messages to connected LYNQ devices.
- Supports four emergency categories:
  - Medical
  - Rescue
  - Food & Water
  - Shelter
- Includes the original sender's device name, GPS coordinates, timestamp, and unique message ID.

### 2.3 Multi-Hop SOS Forwarding
- Forwards received SOS messages to other connected LYNQ devices.
- Preserves the original sender and emergency information.
- Uses unique message IDs to prevent duplicate processing and forwarding loops.
- Uses a maximum hop limit of five.
- Excludes the device from which the message was received when forwarding.

**Implementation status:** Multi-hop forwarding logic is implemented in the application. End-to-end delivery must be verified using multiple physical Android devices.

### 2.4 GPS Location Sharing
- Retrieves the user's current GPS location.
- Includes latitude and longitude in SOS messages.
- Displays the user's current location on the map.
- Allows users to view the location associated with a received SOS.

### 2.5 Interactive Map
- Uses Flutter Map and OpenStreetMap.
- Displays the user's location with a blue marker.
- Displays the selected SOS location with a red marker.
- Supports an expanded map view.
- Opens a full-screen map directly when an SOS message is selected.

### 2.6 SOS Notifications and Details
- Displays received SOS notifications at the top of the application.
- Provides an option to view emergency details.
- Displays the emergency category, sender, timestamp, and GPS coordinates.
- Provides a direct option to view the sender's location on the map.
- Maintains received SOS messages in the SOS Messages section below the SOS button.

### 2.7 Offline Map Support
- Supports loading raster MBTiles map files.
- Stores the selected map in application storage.
- Restores a previously loaded map after restarting the application.
- Uses OpenStreetMap online tiles when an offline map is not loaded.

**Note:** Offline map data must be prepared and loaded onto each device. It is not automatically downloaded by the application.

## 3. Technology Stack

| Component | Technology |
|---|---|
| Frontend | Flutter |
| Programming Language | Dart |
| Nearby Communication | Google Nearby Connections |
| Communication Strategy | P2P_CLUSTER |
| Location Services | Geolocator |
| Map Integration | Flutter Map |
| Map Data | OpenStreetMap |
| Offline Maps | MBTiles |
| File Selection | File Picker |
| Local File Storage | Path Provider |
| Permissions | Permission Handler |

## 4. System Architecture

LYNQ follows a decentralized, peer-to-peer communication approach.

```text
                 LYNQ Application
                        |
              Nearby Connections
                        |
                Device Discovery
                        |
             Connection Establishment
                        |
                  SOS Message
                        |
               Connected Devices
                        |
              Receive and Validate
                        |
              Duplicate Message Check
                        |
                 Hop Limit Check
                        |
              Forward to Other Devices
                        |
                 Display SOS Alert
                        |
                GPS Location Map
```

Each device can act as both an SOS sender and a forwarding device.

## 5. SOS Message Structure

SOS messages are transmitted as JSON-encoded byte payloads.

Example:

```json
{
  "type": "SOS",
  "messageId": "1730000000000-1234",
  "category": "Medical",
  "sender": "LYNQ-1234",
  "latitude": 17.385,
  "longitude": 78.4867,
  "timestamp": "2026-12-03T10:30:00.000",
  "hopCount": 0
}
```

### Message Fields

| Field | Description |
|---|---|
| type | Identifies the message as an SOS |
| messageId | Unique identifier for duplicate detection |
| category | Emergency category |
| sender | Original SOS sender |
| latitude | Original sender's latitude |
| longitude | Original sender's longitude |
| timestamp | Time the SOS was created |
| hopCount | Number of forwarding hops |

## 6. Multi-Hop Communication Example

Consider three connected LYNQ devices:

```text
Phone A  →  Phone B  →  Phone C
```

1. Phone A creates and sends an SOS.
2. Phone B receives and displays the SOS.
3. Phone B checks the message ID and hop count.
4. Phone B forwards the same SOS to its other connected devices.
5. Phone C receives and displays the forwarded SOS.

The original sender information remains unchanged throughout forwarding.

The application currently uses an in-memory set to track processed message IDs. The maximum forwarding hop count is five.

## 7. Application Interface

The main application interface contains:

1. LYNQ branding and application header.
2. Nearby device discovery status.
3. Connected devices and manual connection retry.
4. Current location and interactive map.
5. Emergency category selection.
6. SOS emergency button.
7. SOS Messages section.

When an SOS is received:
- A notification appears at the top of the screen.
- Selecting View opens an emergency details popup.
- Selecting View Location opens a full-screen map.
- Received messages remain available in the SOS Messages section.

## 8. Project Structure

```text
Zynex-Lynq/
│
├── README.md
│
└── mobile/
    ├── android/
    ├── lib/
    │   └── main.dart
    ├── test/
    ├── web/
    ├── pubspec.yaml
    └── pubspec.lock
```

## 9. Installation and Setup

### Prerequisites

- Flutter SDK
- Dart SDK
- Android Studio or Android SDK
- Visual Studio Code (recommended)
- Android physical devices
- Bluetooth and Location permissions

### Clone the Repository

```bash
git clone <repository-url>
```

### Navigate to the Flutter Project

```bash
cd Zynex-Lynq/mobile
```

### Install Dependencies

```bash
flutter pub get
```

### Check the Project

```bash
flutter analyze
```

### Run the Application

```bash
flutter run
```

### Build the Release APK

```bash
flutter build apk --release
```

Generated APK:

```text
build/app/outputs/flutter-apk/app-release.apk
```

## 10. Permissions Required

LYNQ requires Android permissions for its current functionality:

- Bluetooth Scan
- Bluetooth Connect
- Bluetooth Advertise
- Nearby Wi-Fi Devices
- Location access
- Location services enabled

Users must grant the required permissions and enable Bluetooth and Location on their devices.

## 11. Offline Map Setup

1. Obtain a compatible raster MBTiles map file.
2. Load the MBTiles file using the application's file-loading functionality.
3. The application copies the file into its local storage.
4. The map can be restored when the application is reopened.

Each device must have its own offline map file loaded.

## 12. Testing Scenarios

| Test | Expected Result |
|---|---|
| Nearby discovery | LYNQ devices are discovered |
| Automatic connection | Nearby devices connect automatically where supported |
| Manual retry | Users can retry unsuccessful connections |
| Direct SOS | Connected device receives SOS |
| SOS notification | Notification appears at the top |
| SOS details | Emergency information appears in a popup |
| Map navigation | Selecting an SOS opens the sender's location |
| Duplicate prevention | Previously processed SOS is ignored |
| Multi-hop forwarding | Intermediate device forwards SOS |
| Hop limit | Forwarding stops at the configured maximum |
| Offline SOS | Nearby communication works without internet |
| Offline map | Preloaded MBTiles map displays without internet |

Multi-hop delivery must be verified with multiple physical Android devices before it is considered successfully tested.

## 13. Current Limitations

- Multi-hop forwarding depends on devices having suitable active connections.
- The application does not guarantee automatic network-wide mesh formation.
- The maximum forwarding distance is currently limited to five hops.
- Processed message IDs are stored in memory and are not persistent after an application restart.
- Background SOS delivery is not guaranteed; the application is designed for foreground operation.
- Offline maps require preloaded MBTiles data.
- Online OpenStreetMap tiles require internet access.
- Device-name-based connection acceptance is a prototype mechanism, not secure device authentication.
- Delivery acknowledgements and reliable store-and-forward mechanisms are not yet implemented.

## 14. Future Enhancements

- Persistent SOS message storage.
- Reliable message delivery and acknowledgements.
- Improved mesh discovery and connection management.
- Secure device authentication.
- Store-and-forward communication for temporarily disconnected devices.
- Background communication support.
- Improved offline map management.
- Emergency alert prioritization and notification support.

## 15. Team

**Zynex – SolveX Hackathon 2026**

**Project:** LYNQ – Offline Emergency Communication System

*When the world disconnects, we connect.*