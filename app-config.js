// Redpencil Phone — built-in settings (Firebase project: redpencil-phone).
// These Firebase web settings are public identifiers, not passwords; access is protected by the Firestore security rules.
window.RP_FIREBASE_CONFIG = {
  "apiKey": "AIzaSyBjU2s1KlytRYX7Z2BDPz_gc6vImnFI9kA",
  "authDomain": "redpencil-phone.firebaseapp.com",
  "projectId": "redpencil-phone",
  "storageBucket": "redpencil-phone.firebasestorage.app",
  "messagingSenderId": "186989646362",
  "appId": "1:186989646362:web:7ec5efb5a79e09537ab7a3"
};

// Optional TURN relay for strict mobile networks, or set it in the app's Settings.
window.RP_TURN = null;

// Redpencil gateway server (Asterisk SIP gateway + TURN relay), e.g. '203-0-113-10.sslip.io'.
// When set, calls use its relay automatically and the SIP line only needs an extension + password.
window.RP_GATEWAY_HOST = '';
if (window.RP_GATEWAY_HOST) window.RP_TURN_API = 'https://' + window.RP_GATEWAY_HOST + '/turn';
