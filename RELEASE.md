# Android release checklist

The app's Android release build now supports a private upload key. Signing
secrets and keystores are ignored by Git; never commit either file.

1. Generate an upload key and keep a second, secure backup of the keystore:

   ```powershell
   keytool -genkeypair -v -keystore android/upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```

2. Copy `android/key.properties.example` to `android/key.properties` and replace
   every placeholder with the passwords and alias used when generating the key.
   Keep `storeFile=../upload-keystore.jks` if the keystore is in `android/`.

3. Build the Play upload bundle from the project root:

   ```powershell
   flutter build appbundle --release
   ```

   The bundle is written to `build/app/outputs/bundle/release/app-release.aab`.
   Without `android/key.properties`, Gradle can produce a local unsigned release
   artifact, but it cannot be uploaded to Google Play.

4. Before publishing, set the final app version in `pubspec.yaml`, verify the
   production Firebase project and Firestore rules, add the Play App Signing
   upload certificate in Play Console, and provide the store listing and privacy
   policy for the app's account, member, attendance, and payment data.
