import claude from "../../Resources/Logos/claude.svg";
import codex from "../../Resources/Logos/codex-dark.png";
import antigravity from "../../Resources/Logos/antigravity.png";

import rows from "./limits.json";

export const accounts = [
  { provider: "Claude Code", name: "you@work.dev", plan: "Max 5x", logo: claude, rows: rows.claude },
  { provider: "Codex", name: "personal", plan: "Plus", logo: codex, rows: rows.codex },
  { provider: "Antigravity", name: "Antigravity", logo: antigravity, rows: rows.antigravity },
];

export type Account = (typeof accounts)[number];
