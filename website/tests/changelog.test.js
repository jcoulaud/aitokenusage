import { expect, test } from "bun:test";
import { publishedReleases } from "../src/changelog";

const log = `## Unreleased

- Next change.

## 1.0.0 - Pending

- New release.

## 0.9.0 - 2026-02-01

- A \`command\` with <markup>
  & more.
`;

test("only dated releases appear, with wrapped text and escaped code", () => {
  expect(publishedReleases(log)).toEqual([
    { version: "0.9.0", date: "2026-02-01", changes: ["A <code>command</code> with &lt;markup&gt; &amp; more."] },
  ]);
});

test("dating the pending heading publishes the same notes", () => {
  expect(publishedReleases(log.replace("Pending", "2026-03-01"))[0]).toEqual({
    version: "1.0.0", date: "2026-03-01", changes: ["New release."],
  });
  expect(() => publishedReleases(log.replace("Pending", "2026-02-30"))).toThrow();
});
