import { createHash } from "node:crypto";
import { createReadStream } from "node:fs";
import { readFile } from "node:fs/promises";
import { dirname, isAbsolute, join, resolve } from "node:path";
import { CanonicalReplayRunner } from
  "../modules/experiments/canonical-replay.runner.js";

function argumentsForRun(): { mode: "CONTINUE" | "FULL_RERUN";
  manifest: string } {
  const flags = process.argv.slice(2);
  const modeFlag = flags.indexOf("--mode");
  const backupFlag = flags.indexOf("--backup-manifest");
  if (backupFlag < 0 || !flags[backupFlag + 1] ||
      (modeFlag >= 0 && !["continue", "full-rerun"]
        .includes(flags[modeFlag + 1] ?? ""))) {
    throw new Error("Use --mode continue|full-rerun --backup-manifest <manifest.json>.");
  }
  const known = new Set(["--mode", "--backup-manifest",
    flags[modeFlag + 1], flags[backupFlag + 1]]);
  if (flags.some((item) => !known.has(item))) {
    throw new Error("Unknown replay argument.");
  }
  return { mode: flags[modeFlag + 1] === "full-rerun" ?
    "FULL_RERUN" : "CONTINUE", manifest: resolve(flags[backupFlag + 1]!) };
}

async function verifyBackup(path: string): Promise<string> {
  const raw = JSON.parse((await readFile(path, "utf8")).replace(/^\uFEFF/, ""));
  if (raw.databaseArchive !== "database.dump" ||
      !/^[0-9a-f]{64}$/.test(raw.databaseSha256) ||
      !Array.isArray(raw.artifacts)) {
    throw new Error("Backup manifest is invalid.");
  }
  const checksum = async (file: string): Promise<string> => {
    const digest = createHash("sha256");
    for await (const chunk of createReadStream(file)) digest.update(chunk);
    return digest.digest("hex");
  };
  const hash = await checksum(join(dirname(path), raw.databaseArchive));
  if (hash !== raw.databaseSha256) {
    throw new Error("Backup database checksum mismatch.");
  }
  for (const artifact of raw.artifacts) {
    if (typeof artifact.path !== "string" || isAbsolute(artifact.path) ||
        artifact.path.includes("..") || !/^[0-9a-f]{64}$/.test(artifact.sha256)) {
      throw new Error("Backup artifact manifest is invalid.");
    }
    if (await checksum(join(dirname(path), "artifacts", artifact.path)) !==
        artifact.sha256) {
      throw new Error(`Backup artifact checksum mismatch: ${artifact.path}`);
    }
  }
  return hash;
}

async function main(): Promise<void> {
  const args = argumentsForRun();
  const backupSha256 = await verifyBackup(args.manifest);
  const runner = new CanonicalReplayRunner();
  await runner.load();
  const job = await runner.start(args.mode, backupSha256);
  process.stdout.write(`Replay ${job.run_key}: ${job.first_date} to ${job.cutoff_date}\n`);
  await runner.execute();
  process.stdout.write("Canonical replay completed.\n");
}

main().catch((error: unknown) => {
  process.stderr.write(`${error instanceof Error ? error.message : String(error)}\n`);
  process.exitCode = 1;
});
