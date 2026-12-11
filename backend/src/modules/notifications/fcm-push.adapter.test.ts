import assert from "node:assert/strict";
import { test } from "node:test";
import { FcmPushAdapter } from "./fcm-push.adapter.js";

test("FCM receives the canonical notification ID and intended recipient", async () => {
  const adapter = new FcmPushAdapter(() => ({
    async send(payload) {
      assert.ok("token" in payload);
      assert.equal(payload.token, "device-token");
      assert.deepEqual(payload.notification, { title: "Stock low", body: "Review stock." });
      assert.deepEqual(payload.data, { notificationId: "note-id", recipientUserId: "user-id",
        notificationType: "DONATION_STATUS" });
      assert.equal(payload.android?.notification?.tag, "note-id");
      assert.equal(payload.android?.notification?.channelId, "bakery_donations");
      return "projects/example/messages/saved";
    },
  }));
  assert.deepEqual(await adapter.send("device-token", "Stock low", "Review stock.", "note-id", "user-id", "DONATION_STATUS"),
    { providerMessageId: "projects/example/messages/saved" });
});

test("inventory pushes use the Bakery alerts channel and preserve the event identity", async () => {
  for (const type of ["LOW_STOCK", "EXPIRING_BATCH", "EXPIRED_BATCH"]) {
    const adapter = new FcmPushAdapter(() => ({
      async send(payload) {
        assert.deepEqual(payload.notification, { title: "Inventory alert", body: "Review stock." });
        assert.deepEqual(payload.data, {
          notificationId: type, recipientUserId: "manager-id", notificationType: type,
        });
        assert.equal(payload.android?.notification?.channelId, "bakery_alerts");
        assert.equal(payload.android?.notification?.tag, type);
        return `message-${type}`;
      },
    }));
    assert.deepEqual(
      await adapter.send("device-token", "Inventory alert", "Review stock.", type, "manager-id", type),
      { providerMessageId: `message-${type}` },
    );
  }
});

test("only token-specific Firebase errors deactivate registrations", async () => {
  for (const [code, expected] of [
    ["messaging/registration-token-not-registered", "FCM_UNREGISTERED"],
    ["messaging/invalid-registration-token", "FCM_UNREGISTERED"],
    ["messaging/invalid-argument", "FCM_SUBMISSION_FAILED"],
  ]) {
    const adapter = new FcmPushAdapter(() => ({
      async send() { throw { code }; },
    }));
    await assert.rejects(adapter.send("device-token", "Title", "Body", "note-id", "user-id"),
      { message: expected });
  }
});
