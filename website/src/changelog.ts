// The released versions in the repository's CHANGELOG.md, newest first.
import text from "../../CHANGELOG.md?raw";

export interface Release {
  version: string;
  date: string;
  // Each change as HTML: escaped text with `code` spans.
  changes: string[];
}

const html = (line: string) =>
  line
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/`([^`]+)`/g, "<code>$1</code>");

export const releases: Release[] = text
  .split(/^## /m)
  .slice(1)
  .flatMap((section) => {
    const [heading = "", ...body] = section.split("\n");
    const [version = "", date = ""] = heading.split(" - ").map((part) => part.trim());
    if (version === "Unreleased") return [];
    const changes = body
      .join("\n")
      .split(/^- /m)
      .slice(1)
      .map((change) => html(change.replace(/\s+/g, " ").trim()));
    return [{ version, date, changes }];
  });
