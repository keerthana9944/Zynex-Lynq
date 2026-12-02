# LYNQ – Offline Emergency Communication Network

**Team Name:** Zynex  
**Hackathon:** SolveX 2026  
**Domain:** Disaster Management  
**Project Type:** Offline-First Emergency Communication System

## 1. Project Overview

LYNQ is an offline emergency communication application designed to help people communicate during emergencies when internet connectivity is unavailable.

During natural disasters, network failures, and other emergency situations, people may lose access to traditional communication services.

LYNQ addresses this challenge by allowing nearby Android devices running the application to discover each other, establish direct connections, and exchange emergency messages without depending on a central server or internet connection.

## 2. Key Features

### Implemented Features

- **Automatic Nearby Discovery:** Starts advertising and searching for nearby LYNQ devices when the application opens.
- **Automatic Device Connection:** Automatically requests connections to discovered LYNQ devices.
- **Automatic Connection Acceptance:** Accepts incoming connection requests from devices with LYNQ-prefixed names.
- **Offline Communication:** Exchanges SOS messages between connected devices using Google Nearby Connections without requiring internet connectivity.
- **SOS Messaging:** Sends emergency messages to connected LYNQ devices.
- **Emergency Categories:** Supports four emergency categories:
  - Medical
  - Rescue
  - Food & Water
  - Shelter
- **Automatic GPS Fetching:** Requests location permission and fetches the user's current GPS location when the application starts.
- **Interactive Map Preview:** Displays the user's current location on an interactive map using OpenStreetMap.
- **SOS Location Markers:** Displays the selected SOS sender's location with a red marker and the user's own location with a blue marker.
- **Clickable SOS Messages:** Allows users to tap a received SOS message to move the map to the sender's reported location.
- **SOS Message Reception:** Receives and displays emergency category, sender ID, GPS coordinates, and timestamp.

### Planned Features

- Multi-hop SOS message forwarding between nearby devices.
- Store-and-forward communication.
- Duplicate SOS message detection.
- Display all nearby LYNQ devices on the map.
- Offline map tile storage.
- Improved connection recovery and message delivery reliability.

## 3. Technology Stack

| Technology | Purpose |
|---|---|
| Flutter | Mobile application framework |
| Dart | Programming language |
| Google Nearby Connections | Nearby device discovery and communication |
| Geolocator | GPS location retrieval |
| Permission Handler | Android runtime permission management |
| Flutter Map | Interactive map interface |
| OpenStreetMap | Map data and tiles |
| LatLong2 | Geographic coordinates |

## 4. Application Architecture

LYNQ currently uses a peer-to-peer communication approach.

The application follows these steps:

1. Each device advertises itself as a LYNQ device.
2. Each device searches for other nearby LYNQ devices.
3. Discovered devices initiate connection requests automatically.
4. Incoming connections from LYNQ-prefixed devices are automatically accepted.
5. Connected devices exchange SOS messages.
6. Receiving devices display emergency information.
7. Users can select a received SOS message to view the sender's reported location on the map.

The application currently uses the `P2P_CLUSTER` strategy provided by Google Nearby Connections.

**Note:** Multi-hop forwarding is not yet implemented. Nearby Connections provides direct device communication; forwarding messages across multiple devices requires additional application-level logic.

## 5. SOS Message Structure

LYNQ exchanges emergency messages between connected devices using JSON payloads.

Each SOS message contains:

- `type`: Identifies the message as an SOS.
- `messageId`: Unique identifier for the message.
- `category`: Selected emergency category.
- `sender`: Device identifier of the sender.
- `latitude`: Sender's GPS latitude.
- `longitude`: Sender's GPS longitude.
- `timestamp`: Date and time when the SOS was generated.

### Example SOS Payload

```json
{
  "type": "SOS",
  "messageId": "unique-message-id",
  "category": "Food & Water",
  "sender": "LYNQ-3289",
  "latitude": 13.2494404,
  "longitude": 79.1148055,
  "timestamp": "2026-12-02T17:22:57.387276"
}
```

### Received SOS Display

The receiving device displays the emergency information in a structured card containing:

- Emergency category
- Sender device ID
- Sender's latitude and longitude
- Message timestamp

### SOS Location Navigation

When a user taps a received SOS message:

1. The application reads the sender's latitude and longitude from the message.
2. The map moves to the sender's reported location.
3. A red marker identifies the SOS sender.
4. A blue marker identifies the recipient's own location, when available.

This allows users to locate the reported emergency position without manually entering coordinates.

## 6. Map Functionality

The LYNQ home screen includes an interactive map preview under the **Your Location** section.

Map markers:

- **Blue marker:** Current user's GPS location.
- **Red marker:** Selected SOS sender's reported location.

The map supports:

- Zooming and panning.
- Viewing the current GPS position.
- Selecting an SOS message to navigate to its sender's location.
- Refreshing the current GPS location.

The map uses OpenStreetMap tiles through Flutter Map.

**Current limitation:** OpenStreetMap tiles are fetched online. GPS coordinates and SOS communication can work without internet, but map imagery requires internet connectivity until offline map storage is implemented.

## 7. Project Structure

```text
Zynex-Lynq/
│
├── mobile/
│   ├── android/
│   ├── lib/
│   │   └── main.dart
│   ├── pubspec.yaml
│   └── ...
│
└── README.md
```

## 8. Installation and Setup

### Prerequisites

- Flutter SDK
- Dart SDK
- Android Studio or Visual Studio Code
- Android device with Bluetooth and location capabilities

### Clone the Repository

```bash
git clone https://github.com/keerthana9944/Zynex-Lynq.git
cd Zynex-Lynq
```

### Navigate to the Flutter Application

```bash
cd mobile
```

### Install Dependencies

```bash
flutter pub get
```

### Run the Application

Connect an Android device and execute:

```bash
flutter run
```

## 9. Required Permissions

LYNQ requires Android permissions for:

- Bluetooth scanning
- Bluetooth connections
- Bluetooth advertising
- Nearby Wi-Fi devices
- Location access

Location services must be enabled to retrieve GPS coordinates.

Users must grant the required permissions for nearby communication and location retrieval.

## 10. Current Limitations

- Nearby communication depends on compatible devices being within communication range.
- Devices must have the application running and the required permissions and radios enabled.
- Automatic connection acceptance currently relies on the advertised device name. This is a prototype-level check, not secure device authentication.
- SOS delivery is currently limited to directly connected devices.
- Multi-hop forwarding is not yet implemented.
- Map tiles require internet connectivity.
- GPS accuracy depends on device hardware, signal availability, and surroundings.
- SOS delivery is not guaranteed.
- The selected SOS location represents the coordinates included in the received message, not a live-tracked sender location.

## 11. Future Scope

- Implement multi-hop emergency message forwarding.
- Introduce store-and-forward communication.
- Implement duplicate detection using unique message IDs.
- Display all nearby LYNQ devices on the map.
- Implement locally stored offline map tiles.
- Improve connection recovery and message delivery reliability.
- Conduct testing across multiple Android devices in disconnected network conditions.

## 12. Team

**Team Name:** Zynex  
**Project:** LYNQ  
**Event:** SolveX Hackathon 2026

---

**LYNQ – When the world disconnects, we connect.**