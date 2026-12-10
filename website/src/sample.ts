import claude from "../../Resources/Logos/claude.svg";
import codex from "../../Resources/Logos/codex-dark.png";
import antigravity from "../../Resources/Logos/antigravity.png";

export type Row = { label: string; used: number; resets: string; pace: number; runsOut?: string };
export type Account = { provider: string; name: string; plan?: string; logo: ImageMetadata; rows: Row[] };

// Sample accounts at Monday 9:41 PM. `pace` is the share of the window gone by, so a limit used past it runs out before it resets.
export const accounts: Account[] = [
  {
    provider: "Claude Code",
    name: "you@work.dev",
    plan: "Max 5x",
    logo: claude,
    rows: [
      { label: "Session", used: 72, resets: "11:53 PM", pace: 56, runsOut: "At this pace, runs out 10:46 PM" },
      { label: "Week", used: 41, resets: "Fri 7:17 AM", pace: 51 },
    ],
  },
  {
    provider: "Codex",
    name: "personal",
    plan: "Plus",
    logo: codex,
    rows: [
      { label: "Session", used: 18, resets: "1:28 AM", pace: 24 },
      { label: "Week", used: 93, resets: "Wed 12:05 PM", pace: 77, runsOut: "At this pace, runs out Tue 7:26 AM" },
    ],
  },
  { provider: "Antigravity", name: "Antigravity", logo: antigravity, rows: [{ label: "Gemini", used: 34, resets: "3:12 AM", pace: 45 }] },
];
