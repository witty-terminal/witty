# macOS release signing

Configure these GitHub Actions secrets before running the release workflow, including a dry run.

| Secret | Value |
| --- | --- |
| MACOS_CERTIFICATE_BASE64 | Base64 of a password-protected PKCS#12 export containing one Developer ID Application certificate and its private key |
| MACOS_CERTIFICATE_PASSWORD | Export password |
| APPLE_API_KEY_BASE64 | Base64 of the App Store Connect team API private key (.p8) with notarization access |
| APPLE_API_KEY_ID | API key ID |
| APPLE_API_ISSUER_ID | Team issuer UUID |

Use single-line Base64 values. Keep the private keys and export outside the repository.
The macOS release job signs Sparkle and Witty, submits the app to Apple, staples the ticket and checks Gatekeeper before packaging. Missing credentials or a failed assessment stop publication. Ordinary branch and pull request builds retain local ad hoc signing.

After downloading a release, extract it with Archive Utility on a fresh Mac and open Witty in Finder with quarantine intact. Confirm that the app launches and opens a working shell.
