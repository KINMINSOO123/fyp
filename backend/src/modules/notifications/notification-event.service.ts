import type { NotificationType } from "./notification.types.js";
import { FcmPushAdapter } from "./fcm-push.adapter.js";
import type { EventRecipient, NotificationEventRepo } from "./notification-event.repo.js";

export type BusinessEvent = { type: NotificationType;
  severity: "INFO" | "WARNING" | "CRITICAL";
  title: string; message: string; eventKey: string;
  relatedEntityType?: string; relatedEntityId?: string };

const rolesByType: Record<NotificationType, string[]> = {
  LOW_STOCK: ["BAKERY_MANAGER", "SYSTEM_ADMINISTRATOR"],
  EXPIRING_BATCH: ["BAKERY_MANAGER", "SYSTEM_ADMINISTRATOR"],
  EXPIRED_BATCH: ["BAKERY_MANAGER", "SYSTEM_ADMINISTRATOR"],
  LOW_CONFIDENCE: ["BAKERY_MANAGER"],
  LOST_SALES: ["BAKERY_MANAGER"],
  EXCESSIVE_LEFTOVER: ["BAKERY_MANAGER"],
  DONATION_STATUS: ["BAKERY_MANAGER"],
  MODEL_OPERATION_FAILURE: ["SYSTEM_ADMINISTRATOR"],
  EXTERNAL_SERVICE_FAILURE: ["BAKERY_MANAGER", "SYSTEM_ADMINISTRATOR"],
  SYSTEM_FAILURE: ["SYSTEM_ADMINISTRATOR"],
  ADMINISTRATIVE_EVENT: ["SYSTEM_ADMINISTRATOR"],
};
type EventRepo = Pick<NotificationEventRepo, "recipients" | "insert" |
  "tokens" | "skip" | "pending" | "submitted" | "failed" |
  "deactivateToken">;

export class NotificationEventService {
  constructor(private readonly providedRepo?: EventRepo,
    private readonly push: Pick<FcmPushAdapter, "send"> = new FcmPushAdapter()) {}

  private async repo(): Promise<EventRepo> {
    return this.providedRepo ?? new (
      await import("./notification-event.repo.js")
    ).NotificationEventRepo();
  }

  async publish(event: BusinessEvent): Promise<void> {
    if (!event.eventKey.trim() || event.eventKey.length > 200 ||
        !event.title.trim() || !event.message.trim() ||
        event.title.length > 120 || event.message.length > 500 ||
        (event.relatedEntityType === undefined) !==
          (event.relatedEntityId === undefined)) {
      throw new Error("Invalid internal notification event.");
    }
    const repo = await this.repo();
    const recipients = await repo.recipients(event.type,
      rolesByType[event.type]);
    const deliveries: Array<{ recipient: EventRecipient; id: string }> = [];
    for (const recipient of recipients) {
      const saved = await repo.insert(recipient.userId, {
        type: event.type, severity: event.severity, title: event.title,
        message: event.message,
        relatedEntityType: event.relatedEntityType ?? null,
        relatedEntityId: event.relatedEntityId ?? null,
        eventKey: event.eventKey,
      });
      if (saved.created) deliveries.push({ recipient, id: saved.id });
    }
    const outcomes = await Promise.allSettled(deliveries.map(({ recipient, id }) =>
      this.deliver(repo, event, recipient, id)));
    if (outcomes.some((outcome) => outcome.status === "rejected")) {
      throw new Error("Unable to record one or more push delivery outcomes.");
    }
  }

  private async deliver(repo: EventRepo, event: BusinessEvent,
    recipient: EventRecipient, notificationId: string): Promise<void> {
    if (!recipient.pushEnabled) {
      await repo.skip(notificationId, "PUSH_NOT_OPTED_IN");
      return;
    }
    const tokens = await repo.tokens(recipient.userId);
    if (!tokens.length) {
      await repo.skip(notificationId, "NO_ACTIVE_RECIPIENT_TOKEN");
      return;
    }
    for (const token of tokens) {
      const deliveryId = await repo.pending(notificationId, token.id);
      try {
        const submitted = await this.push.send(token.token,
          event.title, event.message, notificationId, recipient.userId, event.type);
        await repo.submitted(deliveryId, submitted.providerMessageId);
      } catch (error) {
        const reason = error instanceof Error &&
          ["FCM_NOT_CONFIGURED", "FCM_AUTH_FAILED", "FCM_UNREGISTERED",
            "FCM_SUBMISSION_FAILED"].includes(error.message) ?
            error.message : "FCM_UNAVAILABLE";
        await repo.failed(deliveryId, reason);
        if (reason === "FCM_UNREGISTERED") {
          await repo.deactivateToken(token.id, recipient.userId);
        }
      }
    }
  }
}
