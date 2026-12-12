import { expect, test } from "bun:test";
import limits from "../src/limits.json";
import alerts from "../src/notifications.json";

test("the built popover uses the checked warning states and alert copy", async () => {
  const page = await Bun.file("dist/index.html").text();
  const warnings = [];
  new HTMLRewriter().on(".hero .pop .r", {
    element(row) {
      warnings.push(row.getAttribute("class").split(" ").includes("warn"));
    },
  }).transform(page);
  expect(warnings).toEqual(Object.values(limits).flat().map((row) => row.warn));
  for (const alert of alerts) {
    expect(page).toContain(alert.title);
    expect(page).toContain(alert.body);
  }
  expect(page).not.toContain("so none repeats");
});

test("the sitemap lists the built changelog", async () => {
  expect(await Bun.file("dist/changelog/index.html").exists()).toBe(true);
  expect(await Bun.file("dist/sitemap.xml").text()).toContain("<loc>https://aitokenusage.app/changelog</loc>");
});
