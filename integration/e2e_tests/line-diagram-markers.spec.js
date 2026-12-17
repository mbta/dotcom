import { expect, test } from "@playwright/test";
import fs from "node:fs";
import sass from "../../assets/node_modules/sass/sass.default.dart.js";

const stylesheet = fs.readFileSync(
  new URL("../../assets/css/_schedule-line.scss", import.meta.url),
  "utf8",
);
const css = sass.compileString(
  `
  $base-spacing: 1rem;
  $z-index-map-popup: 50;
  $black: black;
  $white: white;
  $brand-red-line: red;
  $brand-orange-line: orange;
  $brand-blue-line: blue;
  $brand-green-line: green;
  $brand-silver-line: silver;
  $brand-bus: yellow;
  $brand-commuter-rail: purple;
  $brand-ferry: blue;
  @mixin icon-size($size) {}
  @mixin media-breakpoint-up($size) { @content; }
  ${stylesheet}
  `,
  { logger: sass.Logger.silent },
).css;

test("the vehicle symbol stays above the puck with or without a bearing", async ({
  page,
}) => {
  await page.setContent(`
    <div class="m-line-map__vehicle">
      <div class="m-line-map__vehicle-layer"><svg width="36" height="36"><rect id="halo" width="100%" height="100%"/></svg></div>
      <div class="m-line-map__vehicle-layer"><svg width="28" height="28"><rect id="puck" width="100%" height="100%"/></svg></div>
      <div class="m-line-map__vehicle-layer"><svg width="24" height="24"><rect id="vehicle-symbol" width="100%" height="100%"/></svg></div>
    </div>
  `);
  await page.addStyleTag({ content: css });

  for (const rotation of [null, 45, 135]) {
    const layers = await page.evaluate((degrees) => {
      const layers = document.querySelectorAll(".m-line-map__vehicle-layer");
      for (const layer of [...layers].slice(0, 2)) {
        layer.style.transform = degrees === null ? "" : `rotate(${degrees}deg)`;
      }
      const bounds = document.querySelector(".m-line-map__vehicle").getBoundingClientRect();
      return document
        .elementsFromPoint(
          bounds.left + bounds.width / 2,
          bounds.top + bounds.height / 2,
        )
        .map((element) => element.id)
        .filter((id) => ["vehicle-symbol", "puck", "halo"].includes(id));
    }, rotation);

    expect(layers, `rotation: ${rotation}`).toEqual([
      "vehicle-symbol",
      "puck",
      "halo",
    ]);
  }
});
