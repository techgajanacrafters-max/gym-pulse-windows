# GymPulse Windows release

## Build

Install Flutter and Visual Studio with the Desktop development with C++ workload, then run:

```powershell
flutter pub get
flutter build windows --release
```

The runnable application is the complete `build/windows/x64/runner/Release/` directory. Keep the executable beside its DLLs and `data/` folder. Create a ZIP of that directory to distribute the app.

## Cloud services

The Windows app uses Firebase Authentication, Firestore, and authenticated Cloud Functions. Member photos, gym logos, and payment QR images use short-lived R2 upload and download URLs issued by Firebase Cloud Functions. Deploy `createGymAssetUploadUrl`, `createGymAssetDownloadUrl`, and `deleteGymAsset` before enabling image changes in a new release. Login device registration and reminder actions also require their corresponding Cloud Functions.

Configure the Firebase project secrets `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, and `R2_SECRET_ACCESS_KEY` through Firebase Secret Manager before deploying functions that issue R2 URLs. Never put R2 keys in the Windows app.
