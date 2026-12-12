export interface Release {
  version: string;
  date: string;
  changes: string[];
}

const html = (line: string) =>
  line
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/`([^`]+)`/g, "<code>$1</code>");

export function publishedReleases(text: string): Release[] {
  return text.split(/^## /m).slice(1).flatMap((section) => {
    const [heading = "", ...body] = section.split("\n");
    const match = /^(\d+\.\d+\.\d+) - (\d{4}-\d{2}-\d{2})$/.exec(heading.trim());
    if (!match) return [];
    const [, version, date] = match;
    const timestamp = Date.parse(date);
    if (!Number.isFinite(timestamp) || new Date(timestamp).toISOString().slice(0, 10) !== date) {
      throw new Error(`Invalid release date for ${version}: ${date}`);
    }
    const changes = body
      .join("\n")
      .split(/^- /m)
      .slice(1)
      .map((change) => html(change.replace(/\s+/g, " ").trim()));
    return [{ version, date, changes }];
  });
}
