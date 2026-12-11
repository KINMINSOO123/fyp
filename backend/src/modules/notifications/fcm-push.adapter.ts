import { applicationDefault, getApps, initializeApp } from "firebase-admin/app";
import { getMessaging, type Message, type Messaging } from "firebase-admin/messaging";

const appName = "smart-bakery-fcm";

function messaging(): Pick<Messaging, "send"> {
  const app = getApps().find((item) => item.name === appName) ??
    initializeApp({
      credential: applicationDefault(),
      projectId: process.env.FIREBASE_PROJECT_ID?.trim() || undefined,
    }, appName);
  return getMessaging(app);
}

export class FcmPushAdapter {
  constructor(private readonly client: () => Pick<Messaging, "send"> = messaging) {}

  async send(token: string, title: string, body: string,
    notificationId: string, recipientUserId: string,
    notificationType?: string): Promise<{ providerMessageId: string }> {
    const payload: Message = {
      token,
      notification: { title, body },
      data: { notificationId, recipientUserId, ...(notificationType ? { notificationType } : {}) },
      android: { notification: {
        channelId: notificationType === "DONATION_STATUS" ? "bakery_donations" : "bakery_alerts",
        tag: notificationId, visibility: "private",
      } },
    };

    let provider: Pick<Messaging, "send">;
    try { provider = this.client(); }
    catch { throw new Error("FCM_NOT_CONFIGURED"); }

    try {
      return { providerMessageId: await provider.send(payload) };
    } catch (error) {
      const code = error && typeof error === "object" && "code" in error ? error.code : null;
      if (code === "messaging/registration-token-not-registered" ||
          code === "messaging/invalid-registration-token") throw new Error("FCM_UNREGISTERED");
      if (code === "messaging/authentication-error" || code === "app/invalid-credential")
        throw new Error("FCM_AUTH_FAILED");
      throw new Error("FCM_SUBMISSION_FAILED");
    }
  }
}
