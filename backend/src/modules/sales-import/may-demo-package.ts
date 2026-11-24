import { createHash } from "node:crypto";
import { readPinnedZipEntries } from "./adapted-demo-package.js";
import { MAY_DATASET } from "./adapted-demo-import.js";

const CSV_NAME = "Bakery_Sales_Dummy_20260502_20260531.csv";

export function readMayDemoPackage(zipPath: string): string {
  const csv = readPinnedZipEntries(zipPath, [CSV_NAME]).get(CSV_NAME)!;
  if (createHash("sha256").update(csv).digest("hex") !== MAY_DATASET.csvSha256) {
    throw new Error("The May demonstration CSV differs from the reviewed attachment.");
  }
  return new TextDecoder("utf-8", { fatal: true }).decode(csv);
}
