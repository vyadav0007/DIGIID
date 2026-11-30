# DIGIID — Digital Identity & Intelligent Document Access System

<p align="center">
  <strong>One Identity. Connected. Controlled.</strong>
</p>

<p align="center">
  An integrated digital identity and document access platform combining RFID hardware, a mobile application, a web control centre, and AWS cloud infrastructure.
</p>

---

## Overview

**DIGIID** is a digital identity management system designed to connect physical identity cards with secure digital identity information and permission-based document access.

The platform combines an RFID-based identification interface, an Android application, a web control centre, and a cloud backend to create a connected identity ecosystem.

Instead of treating physical identity cards and digital documents as separate systems, DIGIID provides a unified architecture for identity management, card registration, authentication, and controlled information access.

## Key Features

- **Digital Identity Management:** Centralized identity information and user profiles.
- **RFID Integration:** Physical card identification using an ESP32 and RC522 RFID reader.
- **Mobile Application:** Android application built with Flutter.
- **Web Control Centre:** Identity management, document management, RFID registration, and permissions.
- **Cloud Backend:** AWS-powered authentication, data processing, and storage.
- **Document Vault:** Private cloud document storage.
- **Permission-Based Access:** Controlled information sharing based on user-defined permissions.
- **Authentication and Authorization:** Cognito authentication and backend-side access validation.

## System Architecture

DIGIID consists of four primary components:

| Component | Technology | Responsibility |
|---|---|---|
| Web Control Centre | HTML, CSS, JavaScript | Identity, document, RFID and permission management |
| Mobile Application | Flutter | User interface, RFID scan reception and authenticated requests |
| RFID Hardware | ESP32-WROOM-32 + RC522 | Physical RFID card reading |
| Cloud Infrastructure | AWS | Authentication, authorization, data processing and storage |

### Architecture Diagram

```mermaid
flowchart TD
    A[RFID Card] --> B[RC522 Reader]
    B --> C[ESP32-WROOM-32]
    C --> D[Local Wi-Fi Network]
    D --> E[Flutter Android App]
    E --> F[AWS API Gateway]
    F --> G[AWS Lambda]
    G --> H[Amazon Cognito]
    G --> I[Amazon DynamoDB]
    G --> J[Private Amazon S3]

    K[Web Control Centre] --> F
    K --> L[RFID Registration]
    L --> F
```

The ESP32 communicates with the Flutter application over the local network. The Flutter application communicates with AWS through the authenticated API.

The ESP32 does not directly communicate with AWS.

## How It Works

### 1. RFID Card Registration

The user manually enters the RFID card UID through the DIGIID Web Control Centre.

The website submits the registration request to the AWS backend, which associates the card with the authenticated user's account.

New card registrations can follow a pending verification process before activation.

### 2. Physical RFID Identification

The user presents an RFID card to the RC522 reader.

The RC522 communicates with the ESP32-WROOM-32, which reads the card UID.

### 3. Local Communication

The ESP32 makes the scan event available over the local Wi-Fi network.

The Flutter Android application receives the UID from the ESP32.

### 4. Cloud Verification

The Flutter application submits the UID to the AWS backend using its authenticated Cognito session.

The backend checks:

- User authentication
- RFID card registration
- Card status
- Card ownership
- Access permissions

### 5. Authorized Information Access

After successful authorization, the backend returns only the information the user is permitted to access.

The Flutter application displays the authorized identity information and available documents.

## Security and Privacy

DIGIID follows a permission-based access model.

| Permission | Description |
|---|---|
| PUBLIC | Accessible through explicitly designed public access workflows |
| PRIVATE | Restricted to the owner through authorized workflows |
| APPROVAL_REQUIRED | Requires explicit owner approval for a specific request |

### Security Principles

- AWS Cognito handles user authentication.
- Backend services validate ownership and authorization.
- RFID UIDs act as identifiers, not authentication credentials.
- Private documents are stored in a private S3 bucket.
- Sensitive information is not exposed through ordinary RFID lookup.
- Document access must follow the applicable permission rules.

**Important:** Possession or knowledge of an RFID UID alone does not establish a user's identity or authorize access to private information.

## Technology Stack

### Frontend
- Flutter
- HTML
- CSS
- JavaScript

### Hardware
- ESP32-WROOM-32
- MFRC522 RFID Reader

### AWS Infrastructure
- Amazon Cognito — User authentication
- Amazon API Gateway — API access
- AWS Lambda — Backend processing
- Amazon DynamoDB — Structured application data
- Amazon S3 — Private document storage
- Amazon CloudFront — Web content delivery

## Repository Structure

```text
DIGIID/
│
├── agent-toolkit-for-aws/
│
├── digiid/
│   └── Flutter Android application
│
├── backend/
│   └── lambda_function.py
│
├── web_control_center/
│   └── Web-based identity control centre
│
├── hardware_esp32/
│   └── digiid_esp32_rc522.ino
│
├── AGENTS.md
├── main.py
│
└── README.md
```

## Hardware Requirements

| Component | Purpose |
|---|---|
| ESP32-WROOM-32 DevKit V1 | Microcontroller and local network communication |
| RC522 RFID Module | RFID card detection |
| Compatible RFID Card | Physical identification |
| Android Smartphone | Flutter application and local communication |
| Wi-Fi Hotspot / Network | Local ESP32-to-phone communication |

### RC522 to ESP32 Connections

| RC522 Pin | ESP32 Pin |
|---|---|
| SDA / SS | GPIO 5 |
| SCK | GPIO 18 |
| MOSI | GPIO 23 |
| MISO | GPIO 19 |
| RST | GPIO 22 |
| 3.3V | 3V3 |
| GND | GND |
| IRQ | Not connected |

**Hardware note:** The RC522 must be powered using 3.3V, not 5V.

## Getting Started

### Prerequisites

Install the following tools:

- Git
- Flutter SDK
- Android Studio or compatible Android build environment
- Arduino IDE
- ESP32 board support package
- MFRC522 Arduino library
- AWS CLI
- AWS account with the required services configured

### 1. Clone the Repository

```bash
git clone <YOUR_GITHUB_REPOSITORY_URL>
cd DIGIID
```

### 2. Configure the Flutter Application

```bash
cd digiid
flutter pub get
flutter run
```

For an Android release build:

```bash
flutter build apk --release
```

### 3. Configure the ESP32

1. Open `hardware_esp32/digiid_esp32_rc522.ino` in Arduino IDE.
2. Install the required ESP32 board package.
3. Install the MFRC522 library.
4. Configure the Wi-Fi credentials through a secure local configuration method.
5. Select the appropriate ESP32 board and port.
6. Compile and upload the firmware.

### 4. Configure the Backend

The backend is located in:

```text
backend/lambda_function.py
```

Configure the required AWS services, environment variables, IAM permissions, and API routes according to the backend implementation.

Do not commit AWS credentials, secrets, private keys, or personal data to GitHub.

### 5. Run the Web Control Centre

Open the `web_control_center/` directory and follow its framework-specific setup instructions.

The required commands depend on the existing frontend configuration.

## Project Status

DIGIID is being developed through a software-first implementation followed by physical hardware integration.

| Component | Status |
|---|---|
| Flutter Android application | Build completed |
| ESP32 + RC522 hardware | Physical integration and standalone RFID testing completed |
| ESP32 Wi-Fi connectivity | Connection test completed |
| Web Control Centre | Implemented; workflows require continued verification |
| AWS backend | Implemented; authenticated end-to-end workflows require verification |
| ESP32-to-Flutter communication | Integration and end-to-end verification required |
| Complete RFID-to-AWS workflow | Pending full physical integration testing |

The project status should be updated as integration and testing progress.

## Future Development

Potential future improvements include:

- Secure device pairing and local communication.
- More advanced identity verification.
- Expanded permission and approval workflows.
- Additional identity document formats.
- Improved access auditing.
- Institutional identity system integration.
- Additional hardware and authentication options.

These are potential development directions, not claims of existing functionality.

## Project Vision

DIGIID aims to create a connected identity ecosystem in which physical identification, digital identity, document management, and access permissions operate together.

The goal is to make identity management more integrated, accessible, and privacy-aware while maintaining control over personal information.

---

## Contributing

Contributions, suggestions, and technical feedback are welcome.

For major changes, open an issue first to discuss the proposed implementation.

## License

A license has not yet been specified. All rights remain with the project owner unless a license is added to this repository.

---

<p align="center">
  <strong>DIGIID</strong><br/>
  One Identity. Connected. Controlled.
</p>
