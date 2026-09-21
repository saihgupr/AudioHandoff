# Android TV Development Rules

- Whenever you edit or modify the Android app (`android/`), automatically deploy and open the app on the TV:
  `./deploy.sh atv`
- If deploy.sh has already run, ensure the app is brought to the foreground on Google TV (`192.168.1.105:5555`):
  `adb -s 192.168.1.105:5555 shell am start -n com.saihgupr.audiohandoff/.MainActivity`
