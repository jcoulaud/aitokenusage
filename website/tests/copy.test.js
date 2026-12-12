import { expect, test } from "bun:test";
import { copyCommand } from "../src/copy";

test("copy offers a manual command when the clipboard is absent or blocked", async () => {
  const blocked = { writeText: async () => { throw new Error("Permission denied"); } };
  for (const clipboard of [undefined, blocked]) {
    expect(await copyCommand("brew install", clipboard)).toContain("⌘C");
  }
});

test("successful copy writes the command and clears the fallback", async () => {
  let copied;
  const clipboard = { writeText: async (value) => { copied = value; } };
  expect(await copyCommand("brew install", clipboard)).toBe("");
  expect(copied).toBe("brew install");
});
