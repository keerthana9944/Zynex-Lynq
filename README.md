# LYNQ – Offline Emergency Communication Network

**Team Name:** Zynex  
**Hackathon:** SolveX 2026  
**Domain:** Disaster Management  
**Project Type:** Offline-First Emergency Communication System

> **When the world disconnects, we connect.**

---

## 1. Project Overview

LYNQ is an offline-first emergency communication system designed to help people stay connected during natural disasters such as floods, cyclones and earthquakes, when conventional internet and cellular networks become unavailable.

The system enables nearby Android devices to exchange emergency messages through peer-to-peer communication. Messages are stored locally and forwarded through participating devices until they reach a device with internet connectivity.

Once connectivity is restored, stored emergency messages are synchronized with a central backend and displayed on a rescue coordination dashboard.

LYNQ aims to provide an alternative communication channel that helps affected people request assistance and share critical information during emergencies.

## 2. Problem Statement

During natural disasters, communication infrastructure such as mobile networks and internet services may become damaged or unavailable.

This creates several challenges:

- Victims may be unable to request emergency assistance.
- Rescue teams may not receive information about affected individuals.
- Sharing locations and emergency requirements becomes difficult.
- Important emergency information may not reach affected communities.
- People in isolated areas may struggle to communicate with rescue teams.

There is a need for an alternative communication mechanism that can function without continuous internet connectivity.

## 3. Proposed Solution

LYNQ addresses this challenge through an offline peer-to-peer communication system that allows nearby Android devices to exchange emergency messages.

It uses a **Store-and-Forward** communication mechanism.

### How It Works

1. A user creates an emergency SOS request.
2. The message is saved locally on their device.
3. Nearby participating devices discover and exchange emergency messages.
4. Receiving devices store new messages and forward them to other nearby devices.
5. Duplicate messages are identified using unique message IDs.
6. When a device regains internet connectivity, it synchronizes its stored messages with the backend.
7. Rescue teams can view synchronized emergency requests through a web dashboard.

## 4. Key Features

### 4.1 Offline SOS Messaging
Users can create emergency requests without requiring an active internet connection.

### 4.2 Peer-to-Peer Communication
Nearby Android devices exchange emergency messages using peer-to-peer connectivity.

### 4.3 Store-and-Forward Messaging
Devices temporarily store received messages and forward them to other participating devices.

### 4.4 Location Sharing
Emergency requests can include GPS coordinates or manually entered location details.

### 4.5 Duplicate Message Prevention
Unique message identifiers prevent unnecessary repeated storage and forwarding.

### 4.6 Emergency Resource Requests
Users can communicate requirements such as food, drinking water, medical assistance and rescue support.

### 4.7 Rescue Coordination Dashboard
A centralized dashboard displays synchronized SOS requests, emergency categories and available location information.

## 5. Technology Stack

| Component | Technology |
|---|---|
| Mobile Application | Flutter, Dart |
| Peer-to-Peer Communication | Google Nearby Connections API |
| Local Database | SQLite (sqflite) |
| Location Services | Geolocator |
| Backend | Python, FastAPI |
| Database | PostgreSQL |
| Web Dashboard | React |
| Map Integration | Leaflet |
| Version Control | Git, GitHub |

## 6. System Architecture

LYNQ consists of four major components.

### 6.1 Mobile Application
- Developed using Flutter.
- Provides the emergency SOS interface.
- Collects location information.
- Discovers nearby participating devices.
- Stores emergency messages locally.

### 6.2 Offline Communication Layer
- Uses Google Nearby Connections for peer-to-peer communication.
- Transfers emergency messages between connected devices.
- Implements store-and-forward functionality.
- Prevents duplicate messages.
- Uses message hop limits to control forwarding.

### 6.3 Backend System
- Developed using FastAPI.
- Receives synchronized emergency messages.
- Stores emergency requests in PostgreSQL.
- Provides APIs for the rescue dashboard.

### 6.4 Rescue Dashboard
- Developed using React.
- Displays incoming synchronized emergency requests.
- Shows emergency categories and available locations.
- Helps rescue coordinators monitor requests.

### Architecture Diagram

```text
             ANDROID DEVICES
          ┌─────────┐  ┌─────────┐
          │ Phone A │  │ Phone B │
          └────┬────┘  └────┬────┘
               │            │
               └─────┬──────┘
                     │
                     ▼
          PEER-TO-PEER COMMUNICATION
             (Nearby Connections)
                     │
                     ▼
              LOCAL STORAGE
                 (SQLite)
                     │
                     ▼
             MESSAGE RELAY
          (Store-and-Forward)
                     │
                     ▼
          INTERNET CONNECTIVITY
                     │
                     ▼
              FASTAPI BACKEND
                     │
                     ▼
               POSTGRESQL
                     │
                     ▼
             REACT DASHBOARD
                     │
                     ▼
               RESCUE TEAMS
```

## 7. Message Relay Mechanism

LYNQ uses a store-and-forward mechanism to deliver emergency messages across participating devices.

Each emergency message contains:

- Unique Message ID
- Sender Device ID
- Emergency Category
- Message Content
- GPS Coordinates (if available)
- Timestamp
- Hop Count
- Maximum Hop Limit
- Synchronization Status

### Message Delivery Process

1. Device A creates an emergency request.
2. Device A stores the message locally.
3. Device B receives the message through peer-to-peer communication.
4. Device B checks whether the message ID already exists.
5. If it is a new message, Device B stores it and updates the hop count.
6. Device B forwards the message when another eligible device is available.
7. A device with internet connectivity synchronizes the message with the backend.

## 8. Development Plan

| Day | Development Activities |
|---|---|
| Day 1 | Flutter application setup, SOS interface, GPS integration and offline device communication. |
| Day 2 | Local message storage, forwarding mechanism, backend integration and dashboard development. |
| Day 3 | Final integration, validation, demonstration preparation and presentation. |

## 9. Team Responsibilities

**Team Zynex**

| Role | Responsibilities |
|---|---|
| Frontend Development | Flutter mobile application, SOS interface, GPS integration and React dashboard. |
| Backend Development | FastAPI services, PostgreSQL database, APIs and message synchronization. |
| Software Testing & Validation | Offline communication, message forwarding, duplicate prevention and integration testing. |

## 10. Expected Outcome

The expected outcome is a functional prototype that demonstrates how emergency messages can be exchanged between nearby Android devices without internet connectivity and synchronized with a central rescue dashboard when connectivity becomes available.

The prototype aims to demonstrate:

- Offline SOS creation.
- Device-to-device message transfer.
- Application-managed message forwarding.
- Duplicate message prevention.
- Eventual backend synchronization.
- Emergency request visualization on a dashboard.

## 11. Limitations

- Communication requires participating devices to be powered on and within communication range.
- Message delivery depends on the availability of participating devices.
- Devices without battery power or with damaged hardware cannot participate.
- The rescue dashboard cannot receive messages until a device with internet connectivity synchronizes them.
- GPS availability and accuracy may vary depending on environmental conditions.
- Message delivery is not guaranteed in every disaster situation.

## 12. Future Enhancements

- Improved multi-hop message routing.
- Message delivery acknowledgements and retry mechanisms.
- Low-battery communication mode.
- Secure and authenticated emergency broadcasts.
- Community relay points with backup power.
- Improved emergency message prioritization.
- Expanded device compatibility.

## 13. Project Demonstration

The planned demonstration uses three Android devices.

1. Device A creates an SOS request with internet disabled.
2. Device B receives and stores the request.
3. Device B forwards the request to Device C.
4. Device C receives the forwarded emergency message.
5. Device C reconnects to the internet.
6. The message synchronizes with the backend.
7. The rescue dashboard displays the emergency request.

This demonstrates LYNQ's core offline-to-online communication workflow.

## 14. Future Scope

LYNQ can be extended into a larger emergency communication ecosystem by introducing:

- Community-based communication relay stations.
- Integration with disaster response organizations.
- Secure emergency alert broadcasting.
- Improved routing across larger device networks.
- Support for additional mobile platforms.

## 15. Disclaimer

LYNQ is a hackathon prototype intended to demonstrate an alternative emergency communication approach. It is not a replacement for official emergency services or existing communication infrastructure. It cannot guarantee uninterrupted communication or emergency message delivery in all disaster conditions.

