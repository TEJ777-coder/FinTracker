# FinTracker

An **offline-first Android expense tracker** built with Flutter & Dart that automates expense logging across SMS, live UPI/bank notifications, Gmail transaction alerts, and direct app-to-app UPI payments.

[![Download APK](https://img.shields.io/badge/Download-Android%20APK-brightgreen?style=for-the-badge&logo=android)](https://github.com/TEJ777-coder/FinTracker/releases)
![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?style=for-the-badge&logo=flutter)
![Dart](https://img.shields.io/badge/Dart-3.x-0175C2?style=for-the-badge&logo=dart)
![Platform](https://img.shields.io/badge/Platform-Android-3DDC84?style=for-the-badge&logo=android)

---

## Key Features

### App-to-App UPI & QR Engine
* **Direct UPI Deep-Link Payments:** Initiate payments directly via Google Pay, PhonePe, Paytm, or any installed UPI app using Android Intents.
* **Lifecycle-Aware Return Confirmation:** Detects when you return from the UPI app to confirm and log the transaction cleanly without duplicate entries.
* **Smart Payee & QR Tools:** Recent payees list, live camera QR scanner, custom Receive-QR code generator, and category-first tagging before paying.

### Multi-Source Auto-Sync
* **SMS Transaction Parser:** Reads bank and UPI debit/credit SMS alerts locally on-device with **1-tap notification tagging** to categorize transactions directly from the notification shade.
* **Live Notification Listener:** Captures real-time UPI and banking notifications in the background via Android's Notification Listener Service.
* **Timeout-Safe Gmail Sync:** Integrates Google OAuth 2.0 and the Gmail REST API with parallel batching and smart deduplication to pull email transaction receipts without double-counting SMS/notification entries.

### Copilot Analytics & Multi-Page PDF Reports
* **Visual Dashboards:** Interactive category breakdowns and spending trends powered by FL Chart.
* **Financial Copilot:** Daily burn-rate forecasting, safe-to-spend budget calculations, recurring subscription detection, and anomaly/fraud flagging.
* **Multi-Page PDF Exports:** Generates clean, multi-page financial statements ready to save or share directly from Android.

---

## Tech Stack

| Layer | Technologies |
| :--- | :--- |
| **Framework & Language** | Flutter, Dart |
| **Local Storage** | Offline-first persistence (`shared_preferences`) |
| **Android Native Integrations** | UPI Intents (`url_launcher`), SMS Inbox (`flutter_sms_inbox`), Notification Listener (`notification_listener_service`), Local Notifications (`flutter_local_notifications`), Runtime Permissions (`permission_handler`) |
| **Cloud & Auth** | Google Cloud OAuth 2.0 (`google_sign_in`), Gmail REST API |
| **QR, Charts & Reporting** | `mobile_scanner`, `fl_chart`, Multi-Page PDF Generator, `share_plus` |

---

## Download & Try (Android)

1. Go to the **[Releases](https://github.com/TEJ777-coder/FinTracker/releases)** page.
2. Download `FinTracker-v1.0.apk` (or `app-release.apk`) onto your Android device.
3. Install the APK and grant SMS / Notification access if you want automatic transaction syncing.

---

## Run Locally

```bash
# 1. Clone the repository
git clone [https://github.com/TEJ777-coder/FinTracker.git](https://github.com/TEJ777-coder/FinTracker.git)
cd FinTracker

# 2. Install dependencies
flutter pub get

# 3. Run on a connected Android device
flutter run

# 4. Build release APK
flutter build apk --release
