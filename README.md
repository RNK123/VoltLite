# VoltLite

Contrôle domotique **Tuya / Smart Life** ultra-rapide en Wi-Fi local (protocole Tuya v3.1 / v3.3 / v3.4 + découverte UDP 3.5), construit avec **Flutter** pour **Android** et **Linux natif AOT (Wayland/GTK3, zéro Java)**.

## Fonctionnalités

- **100 % Local (Zéro Cloud)** par défaut : contrôle TCP local (port 6668) < 15 ms, découverte LAN UDP 6666/6667 et résolution automatique des IP.
- **Prises connectées, multiprises, interrupteurs muraux, volets roulants** : suivi puissance (W / V / mA + sparkline), minuterie, renommage des prises individuelles, position & commandes volets.
- **Appairage Wi-Fi intégré** (mode AP UDP 6669 & mode EZ SmartConfig UDP 30011) + **Import Smart Life (QR)** + **Tuya IoT Platform**.
- **Synchro Téléphone ↔ PC** en Wi-Fi local sans saisie (ARP + TCP `/24` + broadcast UDP 47832).
- **Mises à jour intégrées** depuis GitHub Releases (vérification SHA-256, support dépôts privés, redémarrage automatique natif sur Linux).

## Compilation locale

```bash
flutter pub get
flutter test
flutter build linux --release --dart-define=VOLTLITE_VERSION=2.0.0
flutter build apk --release --target-platform android-arm64 --obfuscate --split-debug-info=build/symbols/arm64 --dart-define=VOLTLITE_VERSION=2.0.0
```
