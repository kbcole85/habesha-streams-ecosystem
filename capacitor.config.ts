import type { CapacitorConfig } from "@capacitor/cli";

const config: CapacitorConfig = {
  appId: "com.habeshastreams.app",
  appName: "Habesha Streams",
  webDir: "dist",
  plugins: {
    SplashScreen: {
      launchShowDuration: 2000,
      launchAutoHide: true,
      backgroundColor: "#0a0804",
      androidSplashResourceName: "splash",
      androidScaleType: "CENTER_CROP",
      showSpinner: false,
      splashFullScreen: true,
      splashImmersive: true,
    },
    StatusBar: {
      style: "Dark",
      backgroundColor: "#0a0804",
    },
    PushNotifications: {
      presentationOptions: ["badge", "sound", "alert"],
    },
  },
  ios: {
    // Use CSS env(safe-area-inset-*) for safe-area padding instead of WKWebView's
    // automatic top inset — gives full control over how the notch and home indicator
    // interact with the design.
    contentInset: "never",
  },
  android: {
    allowMixedContent: true,
  },
};

export default config;
