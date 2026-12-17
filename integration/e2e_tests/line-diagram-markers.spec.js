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

const puck = fs.readFileSync(
  new URL("../../priv/static/icon-svg/vehicle-puck.svg", import.meta.url),
  "utf8",
);
const circle = fs.readFileSync(
  new URL("../../priv/static/icon-svg/icon-circle-solid.svg", import.meta.url),
  "utf8",
);
const normalize = fs.readFileSync(
  new URL(
    "../../assets/node_modules/bootstrap/scss/_normalize.scss",
    import.meta.url,
  ),
  "utf8",
);

test("the vehicle symbol stays above the puck with or without a bearing", async ({
  page,
}) => {
  await page.setContent(`
    <div class="m-line-map__vehicle">
      <div class="m-line-map__vehicle-layer" id="puck-layer"></div>
      <div class="m-line-map__vehicle-layer"><svg width="24" height="24"><rect id="vehicle-symbol" width="100%" height="100%"/></svg></div>
    </div>
  `);
  await page.addStyleTag({ content: css });
  await page.addStyleTag({ content: sass.compileString(normalize).css });

  for (const rotation of [null, 45, 135]) {
    const result = await page.evaluate(
      ({ degrees, svg }) => {
        const layer = document.querySelector("#puck-layer");
        layer.innerHTML = svg;
        const puck = layer.querySelector("svg");
        puck.classList.add("m-line-map__puck");
        puck.setAttribute("width", "28");
        puck.setAttribute("height", "28");
        layer.style.transform = degrees === null ? "" : `rotate(${degrees}deg)`;
        const shape = puck.querySelector("path, circle");
        shape.id = "puck";
        const style = getComputedStyle(shape);
        const bounds = document
          .querySelector(".m-line-map__vehicle")
          .getBoundingClientRect();
        return {
          layers: document
            .elementsFromPoint(
              bounds.left + bounds.width / 2,
              bounds.top + bounds.height / 2,
            )
            .map((element) => element.id)
            .filter((id) => ["vehicle-symbol", "puck"].includes(id)),
          stroke: style.stroke,
          strokeWidth: style.strokeWidth,
          paintOrder: style.paintOrder,
          overflow: getComputedStyle(puck).overflow,
          outlineAtEdge: document
            .elementsFromPoint(bounds.left + 1, bounds.top + bounds.height / 2)
            .includes(shape),
        };
      },
      { degrees: rotation, svg: rotation === null ? circle : puck },
    );

    expect(result.layers, `rotation: ${rotation}`).toEqual([
      "vehicle-symbol",
      "puck",
    ]);
    expect(result.stroke).toBe("rgba(0, 0, 0, 0.75)");
    expect(result.strokeWidth).toBe(rotation === null ? "3px" : "5px");
    expect(result.paintOrder).toBe("stroke");
    expect(result.overflow).toBe("visible");
    if (rotation === null) expect(result.outlineAtEdge).toBe(true);
  }
});
